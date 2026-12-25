#!/bin/bash
# Tests for the cnc-project skill's usb-copy.sh, on a folder standing in for /Volumes and a stub
# diskutil that answers info, unmount, mount and eject.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../plugins/unst/skills/cnc-project/scripts/usb-copy.sh"
PASS=0 FAIL=0
T="$(mktemp -d)"; trap 'chmod -R u+rwx "$T"; rm -rf "$T"' EXIT
V="$T/Volumes/STICK"
mkdir -p "$V/old" "$T/nc/a" "$T/bin"
cat > "$T/bin/diskutil" <<'STUB'
#!/bin/sh
echo "$*" >> "$T/calls"
case "$1" in
  info) printf '   Device Node:               /dev/disk99s1\n   Mount Point:               %s\n   File System Personality:   %s\n   Protocol:                  USB\n   Device Location:           %s\n' "${MP:-$2}" "${FS:-MS-DOS FAT32}" "${LOC:-External}" ;;
  mount) [ -z "${CORRUPT:-}" ] || echo bad > "$CORRUPT" ;;
  eject) exit "${EJECT:-0}" ;;
esac
STUB
chmod +x "$T/bin/diskutil"; export T
check() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
has() { case "$OUT" in *"$2"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); printf 'FAIL %s\n  no "%s" in: %s\n' "$1" "$2" "$OUT" ;; esac; }
run() { : > "$T/calls"; OUT="$(VOLUMES_ROOT="$T/Volumes" PATH="$T/bin:$PATH" bash "$SCRIPT" "$@" 2>&1)"; RC=$?; }
ejected() { grep -c '^eject' "$T/calls"; }

echo G1 > "$T/nc/a/one.nc"; echo G2 > "$T/nc/two words.nc"; echo G5 > "$T/nc/UP.NC"
echo x > "$T/nc/._two words.nc"; echo x > "$T/nc/notes.txt"
echo junk > "$V/old/._gone.nc"; echo junk > "$V/.DS_Store"; mkdir "$V/.fseventsd"; echo j > "$V/.fseventsd/1"
echo G9 > "$V/old/gone.nc"; echo keep > "$V/settings.htg"
mkdir -p "$V/.Trashes/501"; echo t > "$V/.Trashes/501/binned.nc"; chmod 000 "$V/.Trashes"

run "$T/nc" STICK; check "copies and exits 0, past a Trash it can't read" "$RC" 0
check "nested file" "$(cat "$V/a/one.nc")" G1
check "name with a space" "$(cat "$V/two words.nc")" G2
check "upper-case extension" "$(cat "$V/UP.NC")" G5
has "counts every file" "3 files match"
check "only G-code is copied" "$([ -e "$V/notes.txt" ] && echo yes)" ""
chmod 755 "$V/.Trashes"
check "no macOS files left" "$(find "$V" -name '._*' -o -name .DS_Store -o -name .fseventsd)" ""
check "other files stay" "$(cat "$V/settings.htg") $(cat "$V/old/gone.nc") $(cat "$V/.Trashes/501/binned.nc")" "keep G9 t"
has "lists G-code the source lacks" "NOT IN SOURCE old/gone.nc"
case "$OUT" in *binned*) FAIL=$((FAIL+1)); echo "FAIL leaves the Trash out of the list" ;; *) PASS=$((PASS+1)) ;; esac
check "remounts before comparing, then ejects" "$(cut -d' ' -f1 "$T/calls" | tr '\n' ' ')" "info unmount mount eject "

run "$T/nc" STICK; check "the same files again are fine" "$RC" 0
echo OTHER > "$V/a/one.nc"
run "$T/nc" STICK; check "stops on a different file of the same name" "$RC $(cat "$V/a/one.nc")" "1 OTHER"
has "names it" "WOULD REPLACE a/one.nc"
run --replace "$T/nc" STICK; check "--replace replaces it" "$RC $(cat "$V/a/one.nc")" "0 G1"

CORRUPT="$V/a/one.nc" run "$T/nc" STICK; check "a bad copy fails and isn't ejected" "$RC $(ejected)" "1 0"
has "names the bad copy" "DIFFERS a/one.nc"
run --replace "$T/nc" STICK
EJECT=1 run "$T/nc" STICK; check "a failed eject fails" "$RC" 1
has "says not to unplug" "not ejected"

for bad in "" . .. ../nc a/b MISSING; do run "$T/nc" "$bad"; check "refuses drive '$bad'" "$RC" 2; done
ln -s / "$T/Volumes/System"; run "$T/nc" System; check "refuses a link (the startup disk)" "$RC" 2
echo junk > "$V/._keep"
FS="APFS" run "$T/nc" STICK; check "refuses a drive that isn't FAT or exFAT" "$RC $(cat "$V/._keep")" "2 junk"
LOC="Internal" run "$T/nc" STICK; check "refuses an internal disk" "$RC" 2
MP="/" run "$T/nc" STICK; check "refuses a folder that isn't the mount point" "$RC" 2
mkdir "$T/empty"; run "$T/empty" STICK; check "refuses a source with no G-code" "$RC" 2
mkdir "$T/nc4"; echo G1 > "$T/nc4/r.nc"; ln -s r.nc "$T/nc4/l.nc"; run "$T/nc4" STICK; check "refuses a linked G-code file" "$RC" 2
mkdir "$T/out"; ln -s "$T/out" "$V/linked"; mkdir -p "$T/nc2/linked"; echo G3 > "$T/nc2/linked/x.nc"
run "$T/nc2" STICK; check "refuses a drive with a link on it" "$RC $(ls "$T/out")" "2 "
rm "$V/linked"
mkdir "$T/nc3"; echo G4 > "$T/nc3/a
b.nc"; run "$T/nc3" STICK; check "refuses a line break in a name" "$RC" 2
check "a refused run ejects nothing" "$(ejected)" 0

echo "$PASS passed, $FAIL failed"; [ "$FAIL" = 0 ]
