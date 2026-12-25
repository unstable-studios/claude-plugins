#!/bin/bash
# Tests for the cnc-project skill's usb-copy.sh, on a folder standing in for /Volumes.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../plugins/unst/skills/cnc-project/scripts/usb-copy.sh"
PASS=0 FAIL=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/Volumes/STICK/old" "$T/nc/a" "$T/bin"
printf '#!/bin/sh\necho "$*" >> "%s"\n' "$T/ejected" > "$T/bin/diskutil"; chmod +x "$T/bin/diskutil"
check() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
run() { OUT="$(VOLUMES_ROOT="$T/Volumes" PATH="$T/bin:$PATH" bash "$SCRIPT" "$@" 2>&1)"; RC=$?; }
V="$T/Volumes/STICK"

echo G1 > "$T/nc/a/one.nc"; echo G2 > "$T/nc/two words.nc"; echo x > "$T/nc/._two words.nc"; echo x > "$T/nc/notes.txt"
echo junk > "$V/old/._gone.nc"; echo junk > "$V/.DS_Store"; mkdir "$V/.fseventsd" "$V/.Spotlight-V100"; echo j > "$V/.fseventsd/1"
echo G9 > "$V/old/gone.nc"; echo keep > "$V/settings.htg"

run "$T/nc" STICK; check "copies and exits 0" "$RC" 0
check "nested file" "$(cat "$V/a/one.nc")" G1
check "name with a space" "$(cat "$V/two words.nc")" G2
check "only .nc files are copied" "$([ -e "$V/notes.txt" ] && echo yes)" ""
check "no macOS files left" "$(find "$V" -name '._*' -o -name .DS_Store -o -name .fseventsd -o -name .Spotlight-V100)" ""
check "other files stay" "$(cat "$V/settings.htg") $(cat "$V/old/gone.nc")" "keep G9"
case "$OUT" in *"NOT IN SOURCE old/gone.nc"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL lists G-code the source lacks: $OUT" ;; esac
check "ejects the drive" "$(cat "$T/ejected")" "eject $V"

for bad in "" . .. ../nc a/b MISSING; do run "$T/nc" "$bad"; check "refuses drive '$bad'" "$RC" 2; done
ln -s / "$T/Volumes/System"; run "$T/nc" System; check "refuses a link (the startup disk)" "$RC" 2
mkdir "$T/empty"; run "$T/empty" STICK; check "refuses a source with no G-code" "$RC" 2
check "a refused run ejects nothing" "$(wc -l < "$T/ejected" | tr -d ' ')" 1

echo "$PASS passed, $FAIL failed"; [ "$FAIL" = 0 ]
