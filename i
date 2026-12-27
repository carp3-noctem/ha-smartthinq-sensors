#!/bin/sh
# Installs the wh27-test build of smartthinq_sensors in Home Assistant.
# The installed version is kept in /config/smartthinq_sensors_original.
set -eu

COMMIT=fec04e60d9fd2e2bc7c6ba1b89d407cdc2cf2140
VERSION=0.43.1b1
CONFIG=${CONFIG:-/config}
TARGET=$CONFIG/custom_components/smartthinq_sensors
SAVED=$CONFIG/smartthinq_sensors_original
STAGED=$CONFIG/smartthinq_sensors_new

fail() {
    echo "FEHLER: $1. Es wurde nichts ausgetauscht."
    exit 1
}

[ -d "$TARGET" ] || fail "$TARGET fehlt"
if grep -q "\"$VERSION\"" "$TARGET/manifest.json"; then
    echo "FERTIG: Version $VERSION ist schon installiert."
    exit 0
fi
[ ! -e "$SAVED" ] || fail "$SAVED gibt es schon"
[ ! -e "$STAGED" ] || fail "$STAGED gibt es schon"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fsSL "https://github.com/carp3-noctem/ha-smartthinq-sensors/archive/$COMMIT.tar.gz" -o "$TMP/lg.tgz" || fail "Download fehlgeschlagen"
tar xzf "$TMP/lg.tgz" -C "$TMP" || fail "Entpacken fehlgeschlagen"
SOURCE=$TMP/ha-smartthinq-sensors-$COMMIT/custom_components/smartthinq_sensors
grep -q "\"$VERSION\"" "$SOURCE/manifest.json" || fail "Falsche Version im Download"

cp -r "$SOURCE" "$STAGED" || fail "Kopieren fehlgeschlagen"
mv "$TARGET" "$SAVED" || fail "Original konnte nicht gesichert werden"
if ! mv "$STAGED" "$TARGET"; then
    mv "$SAVED" "$TARGET"
    fail "Austausch fehlgeschlagen"
fi
echo "FERTIG: Version $VERSION ist installiert. Jetzt fehlt nur noch der Neustart."
