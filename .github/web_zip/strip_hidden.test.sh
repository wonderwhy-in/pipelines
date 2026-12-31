#!/usr/bin/env bash
# Tests for strip_hidden.sh, on small made-up web zips.
#
#   bash .github/web_zip/strip_hidden.test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/strip_hidden.sh"
PASS=0
FAIL=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
# is "<desc>" <got> <want>
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$3] got [$2]"; fi; }

SITE=webDeploy/wondermoveSite
# What a zip must keep, whatever is taken out.
KEPT=(
  webDeploy/flutterWeb/index.html
  "webDeploy/flutterWeb/a[1].js"
  "$SITE/HERO VIDEO.mp4"
  "$SITE/neuropol_x 2/read-this.html"
  "$SITE/.well-known/assetlinks.json"
  "$SITE/.well-known/assetlinks.json.br"
  "$SITE/.well-known/apple-app-site-association"
)

# make_zip <file>...: a new $TMP/web.zip with these files
make_zip() {
  rm -rf "$TMP/src" "$TMP/web.zip"
  local f
  for f in "$@"; do
    mkdir -p "$TMP/src/$(dirname "$f")"
    echo x >"$TMP/src/$f"
  done
  (cd "$TMP/src" && zip -qr "$TMP/web.zip" webDeploy)
}
strip() { # [VAR=value ...]
  OUT=$(env "$@" bash "$SCRIPT" "$TMP/web.zip" 2>&1)
  CODE=$?
}
# the files in the zip, folders left out
files() { unzip -Z1 "$TMP/web.zip" | grep -v '/$' | LC_ALL=C sort; }
sorted() { printf '%s\n' "$@" | LC_ALL=C sort; }

echo "hidden files"
make_zip "${KEPT[@]}" \
  webDeploy/.env webDeploy/.env.br webDeploy/.env.gz \
  webDeploy/flutterWeb/.last_build_id webDeploy/flutterWeb/.last_build_id.br \
  webDeploy/flutterWeb/assets/assets/images/.gitkeep \
  webDeploy/flutterWeb/assets/assets/images/.gitkeep.gz \
  webDeploy/flutterMakeWeb/.cache/deep/seen.txt \
  "webDeploy/flutterMakeWeb/.v[1]/seen.txt" \
  "$SITE/.a name" "$SITE/.well-known/.env"
strip
is "succeeds" "$CODE" 0
is "only the files the server serves are left" "$(files)" "$(sorted "${KEPT[@]}")"
is "no hidden folder is left either" \
  "$(unzip -Z1 "$TMP/web.zip" | sed 's|/\.well-known/|/|' | grep -cE '(^|/)\.')" 0
case "$OUT" in *webDeploy/flutterMakeWeb/.cache/deep/seen.txt*) ok "says what it takes out" ;; *) bad "output: $OUT" ;; esac

echo "nothing to take out"
make_zip "${KEPT[@]}"
before=$(cksum <"$TMP/web.zip")
strip
is "succeeds" "$CODE" 0
is "leaves the zip as it was" "$(cksum <"$TMP/web.zip")" "$before"

echo "what stops the upload"
for gone in assetlinks.json apple-app-site-association; do
  left=()
  for f in "${KEPT[@]}"; do [ "$f" = "$SITE/.well-known/$gone" ] || left+=("$f"); done
  make_zip "${left[@]}"
  strip
  is "no $gone: fails" "$CODE" 1
  case "$OUT" in *"::error::"*"$gone is not in the web zip"*) ok "and says which file" ;; *) bad "output: $OUT" ;; esac
done

# a zip that does not do its work
mkdir "$TMP/bin"
# shellcheck disable=SC2016 # the fake's own variable
printf '#!/bin/sh\nexit "${ZIP_EXIT:?}"\n' >"$TMP/bin/zip"
chmod +x "$TMP/bin/zip"
for code in 0 12; do
  make_zip "${KEPT[@]}" webDeploy/.env
  strip PATH="$TMP/bin:$PATH" ZIP_EXIT="$code"
  is "a hidden file is left (zip exit $code): fails" "$CODE" 1
  case "$OUT" in *"::error::Hidden files are still in the web zip"*webDeploy/.env*) ok "and names it" ;; *) bad "output: $OUT" ;; esac
done
make_zip "${KEPT[@]}" webDeploy/.env
strip PATH="$TMP/bin:$PATH" ZIP_EXIT=15
is "another zip error: fails" "$((CODE != 0))" 1

rm "$TMP/web.zip"
strip
is "no zip: fails" "$((CODE != 0))" 1

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
