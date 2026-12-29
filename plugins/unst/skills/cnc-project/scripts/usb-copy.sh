#!/bin/bash
# Copies a folder's G-code to a USB drive, removes the files macOS adds, checks every copy and
# ejects. Opening a "._" file on the Masso crashes it. Only an external FAT or exFAT drive is
# accepted, and a different file of the same name stops the copy unless --replace is given.
#   usb-copy.sh [--replace] <folder> <drive name>
set -euo pipefail
die() { echo "$*" >&2; exit 2; }
replace=0
[ "${1:-}" != --replace ] || { replace=1; shift; }
[ $# = 2 ] || die "Usage: usb-copy.sh [--replace] <folder> <drive name>"
src="${1%/}" name="$2" root="${VOLUMES_ROOT:-/Volumes}"
case "$name" in "" | . | .. | */*) die "Give the drive's name, as Finder shows it: '$name'" ;; esac
vol="$root/$name"
[ -d "$vol" ] && [ ! -L "$vol" ] || die "No drive at $vol"
[ -d "$src" ] || die "No folder at $src"

info="$(diskutil info "$vol")" || die "diskutil doesn't know $vol"
field() { printf '%s\n' "$info" | sed -n "s/^ *$1: *//p" | head -n 1; }
[ "$(field 'Mount Point')" = "$vol" ] || die "$vol isn't a drive's mount point"
[ "$(field 'Device Location')" = External ] || die "$name isn't an external drive"
case "$(field 'File System Personality')" in *FAT*) ;; *) die "$name isn't FAT or exFAT" ;; esac
dev="$(field 'Device Node')"
[ -n "$dev" ] || die "No device for $vol"

# on_drive <find tests>: everything on the drive but the folders macOS owns, which can be unreadable
on_drive() { find "$vol" \( -name .Trashes -o -name .Spotlight-V100 -o -name .fseventsd -o -name .TemporaryItems \) -prune -o "$@"; }
[ -z "$(on_drive -type l -print)" ] || die "There are links on $name. Remove them first."
nl=$'\n'
[ -z "$(find "$src" -name "*$nl*" -print)" ] || die "A file name in $src has a line break in it."
[ -z "$(find "$src" -type l -iname '*.nc' -print)" ] || die "Some G-code in $src is a link. Copy the real files."
list="$(cd "$src" && find . -type f -iname '*.nc' ! -name '._*' | sed 's|^\./||' | sort)"
[ -n "$list" ] || die "No .nc files in $src"

differs=0
while IFS= read -r f; do
  [ ! -e "$vol/$f" ] || cmp -s "$src/$f" "$vol/$f" || { echo "WOULD REPLACE $f"; differs=1; }
done <<< "$list"
[ "$differs" = 0 ] || [ "$replace" = 1 ] || { echo "Nothing copied. Use --replace if those are old versions."; exit 1; }

export COPYFILE_DISABLE=1
while IFS= read -r f; do
  mkdir -p "$vol/$(dirname "$f")"
  cp "$src/$f" "$vol/$f"
done <<< "$list"
sync
# Remount, so the compare reads the drive and not the Mac's cache
if ! diskutil unmount "$dev" > /dev/null || ! diskutil mount "$dev" > /dev/null; then
  echo "Copied, but not checked: couldn't remount $name." >&2; exit 1
fi
[ -d "$vol" ] || { echo "$name came back under another name. Not checked." >&2; exit 1; }

bad=0
while IFS= read -r f; do
  cmp -s "$src/$f" "$vol/$f" || { echo "DIFFERS $f"; bad=1; }
done <<< "$list"
on_drive -type f \( -name '._*' -o -name .DS_Store \) -exec rm -f {} + || true
for d in .Spotlight-V100 .fseventsd .TemporaryItems; do rm -rf "${vol:?}/$d" 2> /dev/null || true; done
left="$(on_drive \( -name '._*' -o -name .DS_Store \) -print)"
[ -z "$left" ] || { echo "macOS files still there:"; echo "$left"; bad=1; }
while IFS= read -r f; do
  [ -z "$f" ] || [ -f "$src/$f" ] || echo "NOT IN SOURCE $f"
done <<< "$(cd "$vol" && vol=. && on_drive -type f -iname '*.nc' -print | sed 's|^\./||' | sort)"
[ "$bad" = 0 ] || { echo "Not ejected."; exit 1; }
echo "$(printf '%s\n' "$list" | wc -l | tr -d ' ') files match on $name"
diskutil eject "$dev" || { echo "Copied and checked, but not ejected. Don't unplug it yet." >&2; exit 1; }
