#!/usr/bin/env bash
# Tests for runner_ip.sh, with a made-up curl (no network), and for the action that calls it.
#
#   bash .github/actions/copy_to_ec2/runner_ip.test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/runner_ip.sh"
ACTION="$HERE/action.yml"
PASS=0
FAIL=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
# is "<desc>" <got> <want>
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$3] got [$2]"; fi; }

FIRST=checkip.amazonaws.com
SECOND=api.ipify.org
THIRD=ifconfig.me
# what curl is run with, one line per site asked
ASK1="-4 -fsS --max-time 10 https://$FIRST"
ASK2="-4 -fsS --max-time 10 https://$SECOND"
ASK3="-4 -fsS --max-time 10 https://$THIRD/ip"

# the fake: answers with the file named after the site, and exits with its .code
mkdir "$TMP/bin"
cat >"$TMP/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >>"$SITES/asked"
for url; do :; done
site=${url#https://}
site=${site%%/*}
if [ -f "$SITES/$site" ]; then cat "$SITES/$site"; fi
if [ -f "$SITES/$site.code" ]; then exit "$(cat "$SITES/$site.code")"; fi
FAKE
chmod +x "$TMP/bin/curl"

SITES="$TMP/sites"
ENV_FILE="$TMP/github_env"
# a new run: no answers yet, and a line in GITHUB_ENV from an earlier step
new() {
  rm -rf "$SITES"
  mkdir "$SITES"
  echo EARLIER=1 >"$ENV_FILE"
}
# answers <site> <body, printf escapes> [curl exit code]
answers() {
  printf '%b' "$2" >"$SITES/$1"
  if [ -n "${3:-}" ]; then echo "$3" >"$SITES/$1.code"; fi
}
run() {
  OUT=$(cd "$TMP" && PATH="$TMP/bin:$PATH" SITES="$SITES" GITHUB_ENV="$ENV_FILE" bash "$SCRIPT" 2>&1)
  CODE=$?
}
asked() { cat "$SITES/asked" 2>/dev/null; }
env_file() { cat "$ENV_FILE"; }
with_ip() { printf 'EARLIER=1\nIP_ADDRESS=%s' "$1"; }
lines() { printf '%s\n' "$@"; }

echo "first site answers"
new
answers $FIRST '203.0.113.7\n'
answers $SECOND '198.51.100.2'
run
is "succeeds" "$CODE" 0
is "its IP is written" "$(env_file)" "$(with_ip 203.0.113.7)"
is "the other sites are not asked" "$(asked)" "$ASK1"

echo "first site fails"
new
answers $FIRST '' 22
answers $SECOND '198.51.100.2'
run
is "succeeds" "$CODE" 0
is "the second site's IP is used" "$(env_file)" "$(with_ip 198.51.100.2)"
is "the third is not asked" "$(asked)" "$(lines "$ASK1" "$ASK2")"

# refused "<desc>" <answer of the first site>
refused() {
  echo "$1"
  new
  answers $FIRST "$2"
  answers $SECOND '198.51.100.2'
  run
  is "succeeds" "$CODE" 0
  is "only the second site's IP is written" "$(env_file)" "$(with_ip 198.51.100.2)"
  is "says which site, not what it said" "$OUT" \
    "::warning::https://$FIRST did not give this runner's IP address."
}
refused "too many requests, with exit 0" '{"error": "Too Many Requests"}'
refused "a second line after the address" '1.2.3.4\nBASH_ENV=/tmp/x\n'
refused "two lines that would glue into an address" '1.2.3.\n4\n'
refused "shell code after the address" "1.2.3.4; touch $TMP/ran"
if [ -e "$TMP/ran" ]; then bad "the answer ran as shell code"; else ok "nothing ran"; fi
refused "an IPv6 address" '2001:db8::1\n'
refused "an HTML page" '<!DOCTYPE html>\n<html><body>1.2.3.4</body></html>\n'

echo "no site works"
new
answers $FIRST '{"error": "ANSWER-ONE"}'
answers $SECOND '203.0.113.7' 22
answers $THIRD '<html>\n::error::ANSWER-THREE\n</html>'
run
is "fails" "$CODE" 1
is "asks all three, in order, once" "$(asked)" "$(lines "$ASK1" "$ASK2" "$ASK3")"
is "GITHUB_ENV is as it was" "$(env_file)" "EARLIER=1"
is "one error line" "$(printf '%s\n' "$OUT" | grep -c '^::error::')" 1
is "no part of an answer is printed" "$(printf '%s\n' "$OUT" | grep -cE 'ANSWER|203\.0\.113|<html>')" 0
case "$OUT" in
  *"::error::No site gave this runner's IP address"*"server was not touched"*"Run the failed job again"*) ok "says what to do" ;;
  *) bad "output: $OUT" ;;
esac

echo "the action that calls it"
is "does not paste the IP into a script" "$(grep -c 'env\.IP_ADDRESS' "$ACTION")" 0
# shellcheck disable=SC2016 # the text as it is in the file
is "calls runner_ip.sh" "$(grep -cF 'run: bash "$GITHUB_ACTION_PATH/runner_ip.sh"' "$ACTION")" 1

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
