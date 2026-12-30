#!/usr/bin/env bash
# Marks a wonderWhy commit with how QA went in this Deploy run: commit status
# "QA app", success or failure. Run by the report job of 0_deploy.yml.
#
# From the environment:
#   GH_TOKEN        QA_REPORT_KEY: may only write wonderWhy commit statuses
#   SHA             the commit, from the resolve job (empty when resolve failed)
#   BRANCH          the run's branch input, used when it is a full SHA itself
#   BACKEND, WEB    "true" when the app is ticked
#   BACKEND_RESULT  result of the job qa_passed_backend
#   WEB_RESULT      result of the job qa_passed_web
#   GITHUB_RUN_ID   set by GitHub
set -euo pipefail

sha=${SHA:-${BRANCH:-}}
if ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "No commit to mark: this run did not turn its branch into a commit SHA."
  exit 0
fi

# success only when every ticked app passed. An unticked app does not count.
state=success
description=""
add_app() { # <app> <ticked> <result of its qa_passed job>
  [ "$2" = true ] || return 0
  local word=passed
  if [ "$3" != success ]; then
    word="not passed"
    state=failure
  fi
  description="${description:+$description, }$1 $word"
}
add_app backend "${BACKEND:-}" "${BACKEND_RESULT:-}"
add_app web "${WEB:-}" "${WEB_RESULT:-}"
if [ -z "$description" ]; then
  echo "No app is ticked, so nothing was tested: no mark."
  exit 0
fi

if [ -z "${GH_TOKEN:-}" ]; then
  echo "::error::The secret QA_REPORT_KEY is empty, so $sha is not marked. Set it, then re-run this job."
  exit 1
fi

link="https://github.com/wonderwhy-in/pipelines/actions/runs/$GITHUB_RUN_ID"
for try in 1 2 3; do
  if out=$(gh api -X POST "repos/WonderWhyDev/wonderWhy/statuses/$sha" \
    -f state="$state" -f context="QA app" -f description="$description" -f target_url="$link" 2>&1); then
    echo "Marked $sha: QA app $state ($description)"
    exit 0
  fi
  echo "Try $try of 3 failed: $out"
  case "$out" in
    # The key or the commit is not accepted: trying again changes nothing.
    *"(HTTP 401)"* | *"(HTTP 403)"* | *"(HTTP 404)"* | *"(HTTP 422)"*) break ;;
  esac
  if [ "$try" -lt 3 ]; then sleep 5; fi
done
echo "::error::$sha is not marked (QA app $state). Check QA_REPORT_KEY, then re-run this job."
exit 1
