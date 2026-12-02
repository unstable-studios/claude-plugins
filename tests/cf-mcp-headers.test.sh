#!/bin/bash
# Tests for cf-mcp-headers: the Keychain store against a stub `security`, the file store, and
# --store-token against a stub `doppler`. PATH holds only the stubs and the few system tools the
# script uses, so no real doppler, op or security ever runs.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../plugins/unst/scripts/cf-mcp-headers"
PASS=0 FAIL=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/sys" "$T/home"
for t in sh uname cat mkdir rm mv dirname mktemp; do ln -s "$(command -v "$t")" "$T/sys/$t"; done
P="$T/bin:$T/sys"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
check() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$3" "$2"; fi; }
run() { OUT="$(CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" "$@" 2>&1)"; RC=$?; }
runf() { OUT="$(CF_MCP_STORE=file XDG_CONFIG_HOME="$T/cfg" PATH="$P" HOME="$T/home" sh "$SCRIPT" 2>&1)"; RC=$?; }

stub security 'echo abc_DEF-123'
run; check "prints the header as JSON" "$RC $OUT" '0 {"Authorization": "Bearer abc_DEF-123"}'

stub security 'exit 44'
run; check "no token: exit 1" "$RC" 1
case "$OUT" in *"--store-token"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL no token: says how to store it: $OUT" ;; esac

stub security 'echo "abc\"}, \"x\": \"y"'
run; check "token that would break the JSON: exit 1" "$RC" 1

run --bogus; check "unknown argument: exit 2" "$RC" 2

# The success path: the token comes from Doppler (project dotfiles, config base, run from
# $HOME) and reaches `security -i` on stdin only, never in argv. 1Password is never asked.
stub op 'touch "'"$T"'/op-called"; echo op_TOKEN'
doppler_stub() {  # doppler_stub <me exit> <secrets get output> <secrets get exit>
  stub doppler 'echo "$(pwd -P) $*" >> "'"$T"'/doppler-calls"
case "$1" in me) exit '"$1"' ;; secrets) echo "'"$2"'"; exit '"$3"' ;; esac; exit 9'
}
doppler_stub 0 good_TOKEN-1 0
stub security 'echo "$*" >> "'"$T"'/argv"; if [ "$1" = -i ]; then cat >> "'"$T"'/stdin"; else echo good_TOKEN-1; fi'
run --store-token; check "--store-token stores and reads back" "$RC" 0
check "doppler: project, config, attempts, run from HOME" "$(grep secrets "$T/doppler-calls")" \
  "$(cd "$T/home" && pwd -P) secrets get CF_MCP_TOKEN --plain -p dotfiles -c base --attempts 1"
check "token not in argv" "$(grep -c good_TOKEN "$T/argv")" 0
check "token not in doppler's argv" "$(grep -c good_TOKEN "$T/doppler-calls")" 0
check "token on stdin" "$(cat "$T/stdin")" 'add-generic-password -U -s cf-mcp -a cloudflare-readonly -l "Cloudflare read-only token (cf-mcp-headers)" -w good_TOKEN-1'
rm -f "$T/doppler-calls"
OUT="$(CF_MCP_DOPPLER_CONFIG=other CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token 2>&1)"; RC=$?
check "CF_MCP_DOPPLER_CONFIG picks the config" "$RC $(grep secrets "$T/doppler-calls" | sed 's/.* -c //')" "0 other --attempts 1"

doppler_stub 0 "bad token!" 0
run --store-token; check "--store-token rejects an odd token" "$RC" 1

# Doppler missing, signed out, or without the key: fail fast and say what to run.
doppler_stub 1 x 0
run --store-token; check "signed out: exit 1" "$RC" 1
case "$OUT" in *"doppler login"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL signed out: says to run doppler login: $OUT" ;; esac
stub doppler 'case "$1" in me) echo "Doppler Error: dial tcp: lookup api.doppler.com: no such host" >&2; exit 1 ;; esac; exit 9'
run --store-token; check "unreachable: exit 1" "$RC" 1
case "$OUT" in *"signed out or unreachable"*"no such host"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL unreachable: keeps Doppler's error: $OUT" ;; esac
# A DOPPLER_PROJECT / DOPPLER_CONFIG inherited from `doppler run` doesn't change what's read.
doppler_stub 0 good_TOKEN-1 0
rm -f "$T/doppler-calls"
OUT="$(DOPPLER_PROJECT=other DOPPLER_CONFIG=dev CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token 2>&1)"; RC=$?
check "inherited DOPPLER_* are ignored" "$RC $(grep secrets "$T/doppler-calls" | sed 's/.* -p //')" "0 dotfiles -c base --attempts 1"
stub doppler 'echo "$(pwd -P) $*" >> "'"$T"'/doppler-calls"; case "$1" in me) exit 0 ;; secrets) echo "Doppler Error: Could not find requested secret: CF_MCP_TOKEN" >&2; exit 1 ;; esac'
run --store-token; check "key missing: exit 1" "$RC" 1
case "$OUT" in *"config base"*CF_MCP_DOPPLER_CONFIG*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL key missing: names the config and the variable: $OUT" ;; esac
rm -f "$T/bin/doppler"
run --store-token; check "doppler missing: exit 1" "$RC" 1
case "$OUT" in *"isn't installed"*"brew install doppler"*"doppler login"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL doppler missing: says what to install and run: $OUT" ;; esac
check "1Password is never asked" "$([ -e "$T/op-called" ] && echo called)" ""
# The temp file for Doppler's errors is removed, on success and on failure; a failing mktemp
# says so.
mkdir -p "$T/tmp"
doppler_stub 0 good_TOKEN-1 0
stub security 'if [ "$1" = -i ]; then cat > /dev/null; else echo good_TOKEN-1; fi'
OUT="$(TMPDIR="$T/tmp" CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token 2>&1)"; RC=$?
check "temp file removed after a store" "$RC $(ls -A "$T/tmp" | wc -l | tr -d ' ')" "0 0"
doppler_stub 1 x 0
OUT="$(TMPDIR="$T/tmp" CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token 2>&1)"; RC=$?
check "temp file removed after a failure" "$RC $(ls -A "$T/tmp" | wc -l | tr -d ' ')" "1 0"
doppler_stub 0 good_TOKEN-1 0
stub mktemp 'exit 1'
run --store-token; check "mktemp failure: exit 1" "$RC" 1
case "$OUT" in *"couldn't create a temporary file"*) PASS=$((PASS+1)) ;; *) FAIL=$((FAIL+1)); echo "FAIL mktemp failure: says so: $OUT" ;; esac
rm -f "$T/bin/mktemp"

# --store-token - reads stdin (a machine without Doppler).
stub security 'echo "$*" >> "'"$T"'/argv2"; if [ "$1" = -i ]; then cat > /dev/null; else echo piped_TOKEN; fi'
OUT="$(echo piped_TOKEN | CF_MCP_STORE=keychain PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token - 2>&1)"; RC=$?
check "--store-token - stores a piped token" "$RC" 0
check "piped token not in argv" "$(grep -c piped_TOKEN "$T/argv2")" 0

# File store (Linux).
OUT="$(echo file_TOKEN | CF_MCP_STORE=file XDG_CONFIG_HOME="$T/cfg" PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token - 2>&1)"; RC=$?
check "file store: stored" "$RC" 0
check "file store: mode 600" "$(ls -l "$T/cfg/cf-mcp/token" | cut -c1-10)" "-rw-------"
runf; check "file store: prints the header" "$RC $OUT" '0 {"Authorization": "Bearer file_TOKEN"}'
OUT="$(printf 'bad token\n' | CF_MCP_STORE=file XDG_CONFIG_HOME="$T/cfg" PATH="$P" HOME="$T/home" sh "$SCRIPT" --store-token - 2>&1)"; RC=$?
check "file store: odd token refused" "$RC" 1
runf; check "file store: refused token didn't replace the good one" "$OUT" '{"Authorization": "Bearer file_TOKEN"}'
rm "$T/cfg/cf-mcp/token"; runf; check "file store: no token, exit 1" "$RC" 1

echo "cf-mcp-headers: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
