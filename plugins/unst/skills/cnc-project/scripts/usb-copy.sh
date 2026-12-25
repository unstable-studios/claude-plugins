#!/bin/bash
# Copies a folder's G-code to a USB drive, removes the files macOS adds, checks every copy and
# ejects. Opening a "._" file on the Masso crashes it.
#   usb-copy.sh <folder> <drive name>      e.g. usb-copy.sh docs/vcarve/nc SHOP-USB
set -euo pipefail
die() { echo "$*" >&2; exit 2; }
[ $# = 2 ] || die "Usage: usb-copy.sh <folder> <drive name>"
src="${1%/}" name="$2" root="${VOLUMES_ROOT:-/Volumes}"
case "$name" in "" | . | .. | */*) die "Give the drive's name, as Finder shows it: '$name'" ;; esac
vol="$root/$name"
[ -d "$vol" ] && [ ! -L "$vol" ] || die "No drive at $vol"
[ -d "$src" ] || die "No folder at $src"
list="$(cd "$src" && find . -type f -name '*.nc' ! -name '._*' | sed 's|^\./||' | sort)"
[ -n "$list" ] || die "No .nc files in $src"

export COPYFILE_DISABLE=1
while IFS= read -r f; do
  mkdir -p "$vol/$(dirname "$f")"
  cp "$src/$f" "$vol/$f"
done <<< "$list"
sync

find "$vol" -type f \( -name '._*' -o -name .DS_Store \) -delete
for d in .Spotlight-V100 .fseventsd .TemporaryItems; do rm -rf "${vol:?}/$d"; done

bad=0
while IFS= read -r f; do
  cmp -s "$src/$f" "$vol/$f" || { echo "DIFFERS $f"; bad=1; }
done <<< "$list"
left="$(find "$vol" \( -name '._*' -o -name .DS_Store \) -print)"
[ -z "$left" ] || { echo "macOS files still there:"; echo "$left"; bad=1; }
while IFS= read -r f; do
  [ -z "$f" ] || [ -f "$src/$f" ] || echo "NOT IN SOURCE $f"
done <<< "$(cd "$vol" && find . -type f -name '*.nc' | sed 's|^\./||' | sort)"
[ "$bad" = 0 ] || { echo "Not ejected."; exit 1; }
echo "$(printf '%s\n' "$list" | wc -l | tr -d ' ') files match on $name"
diskutil eject "$vol"
