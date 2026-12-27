#!/bin/sh
# Installs the wh27-test build of smartthinq_sensors in Home Assistant.
# The original version is kept in /config/smartthinq_sensors_original.
set -eu

COMMIT=a7d6bfb82a0c0d3c456ad7f724c62f375e1af176
VERSION=0.43.1b2
CONFIG=${CONFIG:-/config}
TARGET=$CONFIG/custom_components/smartthinq_sensors
SAVED=$CONFIG/smartthinq_sensors_original
STAGED=$CONFIG/smartthinq_sensors_new
OLDTEST=$CONFIG/smartthinq_sensors_oldtest

fail() {
    echo "FEHLER: $1. Es wurde nichts ausgetauscht."
    exit 1
}

[ -d "$TARGET" ] || fail "$TARGET fehlt"
if grep -q "\"$VERSION\"" "$TARGET/manifest.json"; then
    echo "FERTIG: Version $VERSION ist schon installiert."
    exit 0
fi
[ ! -e "$STAGED" ] || fail "$STAGED gibt es schon"
[ ! -e "$OLDTEST" ] || fail "$OLDTEST gibt es schon"

# An earlier test build is replaced, anything else is kept as the original
if grep -q '"version": "0\.43\.1b[0-9]*"' "$TARGET/manifest.json"; then
    KEEP=$OLDTEST
else
    KEEP=$SAVED
    [ ! -e "$SAVED" ] || fail "$SAVED gibt es schon"
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fsSL "https://github.com/carp3-noctem/ha-smartthinq-sensors/archive/$COMMIT.tar.gz" -o "$TMP/lg.tgz" || fail "Download fehlgeschlagen"
tar xzf "$TMP/lg.tgz" -C "$TMP" || fail "Entpacken fehlgeschlagen"
SOURCE=$TMP/ha-smartthinq-sensors-$COMMIT/custom_components/smartthinq_sensors
grep -q "\"$VERSION\"" "$SOURCE/manifest.json" || fail "Falsche Version im Download"

cp -r "$SOURCE" "$STAGED" || fail "Kopieren fehlgeschlagen"
mv "$TARGET" "$KEEP" || fail "Bisherige Version konnte nicht gesichert werden"
if ! mv "$STAGED" "$TARGET"; then
    mv "$KEEP" "$TARGET"
    fail "Austausch fehlgeschlagen"
fi
[ "$KEEP" = "$SAVED" ] || rm -rf "$OLDTEST"
echo "FERTIG: Version $VERSION ist installiert. Jetzt fehlt nur noch der Neustart."
