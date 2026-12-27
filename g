#!/bin/sh
# One-time test: does an LG water heater accept a filter reset from the cloud?
# Uses the LG login that smartthinq_sensors has stored in Home Assistant.
# Only the filter counter is written. Nothing is changed in Home Assistant.
set -eu

CONFIG=${CONFIG:-/config}
GATEWAY=${GATEWAY:-https://route.lgthinq.com:46030/v1/service/application/gateway-uri}
WAIT=${WAIT:-25}
STORE=$CONFIG/.storage/core.config_entries
REGISTRY=$CONFIG/.storage/core.device_registry
# Public constants of the ThinQ app, the same as in smartthinq_sensors
SECRET=c053c2a6ddeb7ad97cb0eed0dcb31cf8
APPKEY=LGAO221A02
AUTHPATH=/oauth/1.0/oauth2/token
USERPATH=/users/profile
SENT=nein

stop() {
    echo "ABBRUCH: $1. Reset gesendet: $SENT."
    exit 1
}

for tool in curl jq sha1sum base64; do
    command -v $tool >/dev/null || stop "Programm $tool fehlt"
done
for file in "$STORE" "$REGISTRY"; do
    [ -r "$file" ] || stop "$file ist nicht lesbar"
done

umask 077
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# hex digest on stdin -> bytes
bytes() {
    hex=$(cut -c1-40)
    while [ -n "$hex" ]; do
        rest=${hex#??}
        printf "\\$(printf %03o "0x${hex%"$rest"}")"
        hex=$rest
    done
}

# pad VALUE: the key as a 64 byte block, xor VALUE
pad() {
    key=$SECRET
    i=0
    while [ $i -lt 64 ]; do
        code=0
        if [ -n "$key" ]; then
            rest=${key#?}
            code=$(printf %d "'${key%"$rest"}")
            key=$rest
        fi
        printf "\\$(printf %03o $((code ^ $1)))"
        i=$((i + 1))
    done
}

# sign TEXT: base64 of HMAC-SHA1
sign() {
    { pad 54; printf %s "$1"; } | sha1sum | bytes >"$T/inner"
    { pad 92; cat "$T/inner"; } | sha1sum | bytes | base64
}

now() { LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000'; }

entry() {
    jq -r --arg k "$1" '[.data.entries[] | select(.domain == "smartthinq_sensors")][0].data[$k] // empty' "$STORE"
}

# api URL [BODY]: call the ThinQ API, the answer is in $T/out
api() {
    {
        cat "$T/headers"
        echo "x-message-id: $(cat /proc/sys/kernel/random/uuid)"
    } >"$T/h"
    if [ $# -gt 1 ]; then
        printf %s "$2" >"$T/body"
        curl -sS -m 30 -H @"$T/h" --data-binary @"$T/body" -o "$T/out" "$1" || return 1
    else
        curl -sS -m 30 -H @"$T/h" -o "$T/out" "$1" || return 1
    fi
    CODE=$(jq -r '.resultCode // "ohne Code"' "$T/out" 2>/dev/null) || CODE=unlesbar
    # LG refuses unofficial clients with these codes: do not insist
    case $CODE in
    9006 | 9012) stop "LG lehnt den Zugriff ab ($CODE)" ;;
    esac
    [ "$CODE" = 0000 ]
}

# counter: current remaining hours of the filter in NOW
counter() {
    api "$THINQ/service/devices/$DEVICE/control" \
        '{"ctrlKey":"allEventEnable","command":"Set","dataKey":"airState.mon.timeout","dataValue":"70"}' || true
    api "$THINQ/service/devices/$DEVICE" || stop "Status nicht lesbar ($CODE)"
    NOW=$(jq -r '.result.snapshot["airState.filterMngStates.useTime"] // empty | floor' "$T/out")
    MAX=$(jq -r '.result.snapshot["airState.filterMngStates.maxTime"] // empty | floor' "$T/out")
    TYPE=$(jq -r '.result.snapshot.static.deviceType // empty' "$T/out")
    ONLINE=$(jq -r '.result.snapshot.online // empty' "$T/out")
    [ -n "$NOW" ] && [ -n "$MAX" ] || stop "Kein Filterzähler im Status"
}

# changed: the counter moved by more than the normal countdown
changed() { [ "$NOW" -gt "$BEFORE" ] || [ $((BEFORE - NOW)) -gt 2 ]; }

# try USETIME: send a reset, wait until the counter changes
try() {
    BODY=$(jq -nc --argjson use "$1" --argjson max "$MAX" --argjson day "$(date -u +%Y%m%d)" '{
        ctrlKey: "filterMngStateCtrl", command: "Set", dataSetList: {
            "airState.filterMngState.useTime": $use,
            "airState.filterMngState.remainTime": $max,
            "airState.filterMngState.maxTime": $max,
            "airState.filterMngState.changeDate": $day}}')
    SENT=ja
    api "$THINQ/service/devices/$DEVICE/control-sync" "$BODY" || true
    echo "Reset mit Wert $1: LG antwortet $CODE"
    n=0
    while [ $n -lt 3 ]; do
        sleep "$WAIT"
        counter
        ! changed || break
        n=$((n + 1))
    done
    echo "Zähler danach: $NOW von $MAX"
}

TOKEN=$(entry token)
REGION=$(entry region)
LANGUAGE=$(entry language)
[ -n "$TOKEN" ] && [ -n "$REGION" ] && [ -n "$LANGUAGE" ] || stop "Keine LG-Anmeldung gefunden"
# An own client ID, so that the one of Home Assistant is not used here
CLIENT=$(cat /proc/sys/kernel/random/uuid /proc/sys/kernel/random/uuid | tr -d '\n-')

# The enabled LG device in Home Assistant. The replaced one stays in the LG
# account, it is disabled in Home Assistant and must never be addressed.
DEVICES=$(jq -r '.data.devices[] | select(.disabled_by == null) | .identifiers[]
    | select(.[0] == "smartthinq_sensors") | .[1]' "$REGISTRY")
# shellcheck disable=SC2086
set -- $DEVICES
[ $# -eq 1 ] || stop "$# aktive LG-Geräte in Home Assistant, erwartet war 1"
DEVICE=$1

cat >"$T/headers" <<EOF
Accept: application/json
Content-Type: application/json;charset=UTF-8
x-api-key: VGhpblEyLjAgU0VSVklDRQ==
x-client-id: $CLIENT
x-country-code: $REGION
x-language-code: $LANGUAGE
x-service-code: SVC202
x-service-phase: OP
x-thinq-app-level: PRD
x-thinq-app-os: ANDROID
x-thinq-app-type: NUTS
x-thinq-app-ver: 5.0.1200
x-thinq-security-key: nuts_securitykey
EOF

api "$GATEWAY" || stop "LG nicht erreichbar"
THINQ=$(jq -r '.result.thinq2Uri // empty' "$T/out")
OAUTH=$(jq -r '.result.uris.empOauthBaseUri // .result.empOauthBaseUri // empty' "$T/out")
[ -n "$THINQ" ] && [ -n "$OAUTH" ] || stop "Antwort von LG unvollständig"
THINQ=${THINQ%/}
OAUTH=${OAUTH%/}

# Access token
printf %s "$TOKEN" >"$T/token"
FORM="grant_type=refresh_token&refresh_token=$(jq -rRs @uri "$T/token")"
DATE=$(now)
printf %s "$FORM" >"$T/body"
cat >"$T/h" <<EOF
Accept: application/json
x-lge-appkey: $APPKEY
x-lge-oauth-signature: $(sign "$AUTHPATH?$FORM
$DATE")
x-lge-oauth-date: $DATE
EOF
curl -sS -m 30 -H @"$T/h" --data-binary @"$T/body" -o "$T/out" "$OAUTH$AUTHPATH" || stop "Anmeldung nicht erreichbar"
ACCESS=$(jq -r '.access_token // empty' "$T/out" 2>/dev/null) || ACCESS=
[ -n "$ACCESS" ] || stop "LG lehnt die Anmeldung ab"

# User number
DATE=$(now)
cat >"$T/h" <<EOF
Accept: application/json
Authorization: Bearer $ACCESS
X-Lge-Svccode: SVC202
X-Application-Key: 6V1V8H2BN5P9ZQGOI5DAQ92YZBDO3EK9
lgemp-x-app-key: $APPKEY
X-Device-Type: M01
X-Device-Platform: ADR
x-lge-oauth-date: $DATE
x-lge-oauth-signature: $(sign "$USERPATH
$DATE")
EOF
curl -sS -m 30 -H @"$T/h" -o "$T/out" "$OAUTH$USERPATH" || stop "Benutzerprofil nicht erreichbar"
USERNO=$(jq -r '.account.userNo // empty' "$T/out" 2>/dev/null) || USERNO=
[ -n "$USERNO" ] || stop "Benutzerprofil nicht lesbar"
cat >>"$T/headers" <<EOF
x-emp-token: $ACCESS
x-user-no: $USERNO
EOF

# LG expects a registered client ID (see upstream pull request 1047)
api "$THINQ/service/users/client" \
    "$(jq -nc --arg c "$REGION" --arg l "$LANGUAGE" '{type: "NUTS", countryCode: $c, langCode: $l}')" ||
    stop "LG registriert den Test nicht ($CODE)"

counter
[ "$TYPE" = 406 ] && [ "$ONLINE" = true ] || stop "Das Gerät ist kein laufendes Warmwassergerät"
START=$NOW
BEFORE=$NOW
echo "Zähler vorher: $BEFORE von $MAX"
[ "$MAX" -eq 4320 ] && [ "$BEFORE" -gt 4200 ] || stop "Der Zählerstand passt nicht zur WH27"
[ "$BEFORE" -lt "$MAX" ] || stop "Der Zähler steht schon auf voll, ein Test wäre nicht erkennbar"

# On the WH27 useTime counts down, so the full time is tried first
try "$MAX"
changed || try 0
if [ "$NOW" -lt "$BEFORE" ] && changed; then
    echo "Der Zähler ist gefallen, ich setze ihn wieder auf voll."
    BEFORE=$NOW
    try "$MAX"
fi

if [ "$NOW" = "$MAX" ]; then
    echo "FERTIG: Der Zähler ist auf voll gesprungen."
elif [ $((START - NOW)) -gt 2 ]; then
    echo "FERTIG: Der Zähler ist gefallen. Bitte OK an der WH27 3 Sekunden halten."
else
    echo "FERTIG: Der Reset hat nicht gewirkt."
fi
