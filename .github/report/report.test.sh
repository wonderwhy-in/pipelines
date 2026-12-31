#!/usr/bin/env bash
# Tests for report.sh: how a deploy run went -> the commit status "QA app",
# "QA agents", "QA connector", "QA mobile" or "Tests mobile".
# gh and sleep are fakes on PATH.
#
#   bash .github/report/report.test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/report.sh"
PASS=0
FAIL=0
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }
# is "<desc>" <got> <want>
is() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: want [$3] got [$2]"; fi; }

# The fake gh notes its arguments and answers call n with line n of $FAKE/answers
# (the last line from then on): ok, net (no network) or an HTTP status.
mkdir "$TMP/bin"
cat >"$TMP/bin/gh" <<'GH'
#!/usr/bin/env bash
{ echo CALL; printf '%s\n' "$@"; } >>"$FAKE/calls"
n=$(grep -cx CALL "$FAKE/calls")
answer=$(sed -n "${n}p" "$FAKE/answers")
[ -n "$answer" ] || answer=$(tail -n 1 "$FAKE/answers")
case "$answer" in
  ok) echo '{}' ;;
  net) echo 'error connecting to api.github.com' >&2; exit 1 ;;
  *) echo "gh: Refused (HTTP $answer)" >&2; exit 1 ;;
esac
GH
printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/sleep"
chmod +x "$TMP/bin/gh" "$TMP/bin/sleep"

KEY=fake-report-key
SHA1=0123456789abcdef0123456789abcdef01234567
SHA2=89abcdef0123456789abcdef0123456789abcdef
LEAKED=0
TOO_LONG=0

# report "<answers of gh>" [VAR=value ...]: both apps ticked and passed unless said
report() {
  local answers=$1
  shift
  : >"$TMP/calls"
  # shellcheck disable=SC2086 # one answer per word
  printf '%s\n' $answers >"$TMP/answers"
  OUT=$(env PATH="$TMP/bin:$PATH" FAKE="$TMP" GH_TOKEN="$KEY" SHA="$SHA1" BRANCH=main \
    BACKEND=true WEB=true BACKEND_RESULT=success WEB_RESULT=success GITHUB_RUN_ID=424242 \
    "$@" bash "$SCRIPT" 2>&1)
  CODE=$?
  case "$OUT" in *"$KEY"*) LEAKED=1 ;; esac
  local d
  d=$(sent description)
  [ "${#d}" -le 140 ] || TOO_LONG=1
}
# sent <field>: what the last call sent in -f <field>=...
sent() { sed -n "s/^$1=//p" "$TMP/calls" | tail -n 1; }
calls() { grep -cx CALL "$TMP/calls"; }
# marked "<desc>" <state> "<description>"
marked() { is "$1" "$CODE $(sent state) $(sent description)" "0 $2 $3"; }

echo "the mark"
report ok
marked "both passed: success" success "backend passed, web passed"
is "posts to the commit's statuses" "$(grep '^repos/' "$TMP/calls")" "repos/WonderWhyDev/wonderWhy/statuses/$SHA1"
is "context" "$(sent context)" "QA app"
is "link has the run id" "$(sent target_url)" "https://github.com/wonderwhy-in/pipelines/actions/runs/424242"
is "one call" "$(calls)" 1
report ok WEB_RESULT=failure
marked "backend passed, web failed: failure" failure "backend passed, web not passed"
report ok BACKEND_RESULT=failure
marked "backend failed, web passed: failure" failure "backend not passed, web passed"
report ok WEB=false WEB_RESULT=skipped
marked "only backend ticked: web does not count" success "backend passed"
report ok BACKEND=false BACKEND_RESULT=skipped
marked "only web ticked: backend does not count" success "web passed"
report ok WEB_RESULT=skipped
marked "a ticked app whose verdict was skipped has not passed" failure "backend passed, web not passed"
report ok BACKEND_RESULT=cancelled WEB_RESULT=cancelled
marked "cancelled: failure" failure "backend not passed, web not passed"
report ok BACKEND=false WEB=false BACKEND_RESULT=skipped WEB_RESULT=skipped
is "no app ticked: no success mark" "$CODE $(calls)" "0 0"

echo "which commit"
report ok BRANCH="$SHA2"
is "the SHA of resolve wins over the input" "$(grep '^repos/' "$TMP/calls")" "repos/WonderWhyDev/wonderWhy/statuses/$SHA1"
report ok SHA= BRANCH="$SHA2" BACKEND_RESULT=skipped WEB_RESULT=skipped
marked "resolve failed, full SHA as input: failure" failure "backend not passed, web not passed"
is "on that SHA" "$(grep '^repos/' "$TMP/calls")" "repos/WonderWhyDev/wonderWhy/statuses/$SHA2"
report ok SHA= BRANCH=feature/x BACKEND_RESULT=skipped WEB_RESULT=skipped
is "resolve failed, branch name as input: exit 0, no call" "$CODE $(calls)" "0 0"
case "$OUT" in *"No commit to mark"*) ok "and says so" ;; *) bad "message: $OUT" ;; esac
report ok SHA= BRANCH="${SHA2:0:10}"
is "a short SHA is not enough: exit 0, no call" "$CODE $(calls)" "0 0"

echo "the key"
report ok GH_TOKEN=
is "empty key: red, no call" "$CODE $(calls)" "1 0"
case "$OUT" in *"::error::"*QA_REPORT_KEY*) ok "names the secret" ;; *) bad "message: $OUT" ;; esac
for status in 401 403 404 422; do
  report "$status"
  is "HTTP $status: red after one call" "$CODE $(calls)" "1 1"
done

echo "the network"
report "net ok"
is "one error, then success" "$CODE $(calls) $(sent state)" "0 2 success"
report "net net ok"
is "the third try still counts" "$CODE $(calls)" "0 3"
report net
is "3 errors: red" "$CODE $(calls)" "1 3"
case "$OUT" in *"::error::"*) ok "says the commit is not marked" ;; *) bad "message: $OUT" ;; esac
report "502 ok"
is "a server error is tried again" "$CODE $(calls)" "0 2"

echo "agents, connector and mobile"
# What their report jobs send: no app ticks, one verdict result.
one() { # <answers> <mark> <result> [VAR=value ...]
  local answers=$1 mark=$2 result=$3
  shift 3
  report "$answers" MARK="$mark" RESULT="$result" BACKEND= WEB= BACKEND_RESULT= WEB_RESULT= "$@"
}
for app in agents connector mobile; do
  one ok "QA $app" success
  marked "$app passed" success "$app passed"
  is "$app: context" "$(sent context)" "QA $app"
  is "$app: on the commit" "$(grep '^repos/' "$TMP/calls")" "repos/WonderWhyDev/wonderWhy/statuses/$SHA1"
  for result in failure cancelled skipped ""; do
    one ok "QA $app" "$result"
    marked "$app, verdict '$result': not passed" failure "$app not passed"
  done
  one ok "QA $app" skipped SHA= BRANCH="$SHA2"
  is "$app: verify failed, full SHA as input" "$(sent state) $(grep '^repos/' "$TMP/calls")" \
    "failure repos/WonderWhyDev/wonderWhy/statuses/$SHA2"
  one ok "QA $app" skipped SHA= BRANCH=main
  is "$app: no SHA: exit 0, no call" "$CODE $(calls)" "0 0"
done
echo "the mobile tests"
one ok "Tests mobile" success
marked "tests passed: success" success "mobile passed"
is "context" "$(sent context)" "Tests mobile"
is "on the commit" "$(grep '^repos/' "$TMP/calls")" "repos/WonderWhyDev/wonderWhy/statuses/$SHA1"
for result in failure cancelled skipped ""; do
  one ok "Tests mobile" "$result"
  is "verdict '$result': no mark at all" "$CODE $(calls)" "0 0"
done
one ok "Tests mobile" success SHA= BRANCH=main
is "no SHA: exit 0, no call" "$CODE $(calls)" "0 0"
one 401 "Tests mobile" success
is "a refused key is red" "$CODE $(calls)" "1 1"

one 401 "QA agents" success
is "a refused key is red after one call" "$CODE $(calls)" "1 1"
for mark in "QA other" "qa agents" "QA app, QA agents" "Tests app" "ci/build"; do
  one ok "$mark" success
  is "unknown mark '$mark': red, no call" "$CODE $(calls)" "1 0"
done
case "$OUT" in *"::error::MARK is not one of"*) ok "and says why" ;; *) bad "message: $OUT" ;; esac
one ok "QA other" success SHA= BRANCH=main
is "unknown mark without a SHA: red too" "$CODE $(calls)" "1 0"
report ok MARK="QA app"
marked "\"QA app\" by name is the app mark" success "backend passed, web passed"

echo "all runs above"
is "the key was never printed" "$LEAKED" 0
is "no description over 140 characters" "$TOO_LONG" 0

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
