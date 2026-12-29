#!/usr/bin/env bash
# Wait until the long test jobs of this run are in the queue.
#
#   bash long_jobs_queued.sh <run_id> <kind>...     kind: "Web E2E", "Android E2E"
#
# GitHub gives free runners to jobs in the order they were queued, and an account
# runs only so many at once. The long browser and phone jobs decide when a run
# ends, so the jobs that wait for this script must queue behind them. Deploy run
# 52451719973 queued the small jobs first and took 21.4 min; Branch check
# 52450475577, with the browser jobs first, was done testing after 16.4 min.
#
# A kind's jobs are those whose name (after the last " / ") starts with the
# kind: "e2e / Web E2E (plan)", "mobile / Android E2E Suite (mobile_owner)".
# A kind is done when its "(plan)" job has completed and
# - the plan did not succeed (no jobs will come), or
# - another job of the kind is in the list, or
# - no such job came within 15s (the plan had nothing to run).
# After 90s in all it gives up with a notice. It exits 0 whatever happens (only
# a wrong call exits 2): it must never turn a run red.
#
# Needs gh with GH_TOKEN and GITHUB_REPOSITORY. The tests set E2E_JOBS_DIR to a
# dir with one <n>.json per read (the jobs API's answer to the n-th read; the
# last one repeats, none at all is an API error) instead, and shorten the pause
# and the limits with LONG_JOBS_PAUSE, LONG_JOBS_GRACE and LONG_JOBS_LIMIT.
set -euo pipefail

usage='usage: long_jobs_queued.sh <run_id> <kind>...'
run=${1:?$usage}
case "$run" in
  *[!0-9]*)
    echo "long_jobs_queued: run_id must be a number, got '$run'" >&2
    exit 2
    ;;
esac
shift
[ $# -gt 0 ] || {
  echo "$usage" >&2
  exit 2
}
kinds=("$@")

pause=${LONG_JOBS_PAUSE:-4}
grace=${LONG_JOBS_GRACE:-15}
limit=${LONG_JOBS_LIMIT:-90}

reads=0
jobs=""
# Puts the run's jobs into $jobs, one JSON document per page; empty on an error.
read_jobs() {
  reads=$((reads + 1))
  if [ -n "${E2E_JOBS_DIR:-}" ]; then
    local n=$reads
    while [ "$n" -gt 1 ] && [ ! -f "$E2E_JOBS_DIR/$n.json" ]; do n=$((n - 1)); done
    jobs=$(cat "$E2E_JOBS_DIR/$n.json" 2>/dev/null) || jobs=""
  else
    jobs=$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$run/jobs?per_page=100" 2>/dev/null) || jobs=""
  fi
}

# state <kind>: queued, empty (plan done, no job yet), over (plan did not
# succeed) or waiting.
state() {
  printf '%s' "$jobs" | jq -rs --arg kind "$1" '
    [.[].jobs[]? | .name |= split(" / ")[-1] | select(.name | startswith($kind + " "))] as $of
    | ([$of[] | select(.name == $kind + " (plan)")][0]) as $plan
    | if $plan.status != "completed" then "waiting"
      elif $plan.conclusion != "success" then "over"
      elif any($of[]; .name != $kind + " (plan)") then "queued"
      else "empty"
      end
  ' 2>/dev/null || echo waiting
}

finished=() # by the kind's index: set once it is done
planned=()  # by the kind's index: when its plan was first seen without jobs
while :; do
  read_jobs
  missing=""
  for i in "${!kinds[@]}"; do
    [ -z "${finished[i]:-}" ] || continue
    why=""
    case "$(state "${kinds[i]}")" in
      queued) why="jobs queued" ;;
      over) why="its plan did not succeed" ;;
      empty)
        [ -n "${planned[i]:-}" ] || planned[i]=$SECONDS
        [ $((SECONDS - planned[i])) -lt "$grace" ] || why="nothing to run"
        ;;
    esac
    if [ -n "$why" ]; then
      finished[i]=1
      echo "${kinds[i]}: done, $why (waited ${SECONDS}s, read $reads)"
    else
      missing="${missing:+$missing, }${kinds[i]}"
    fi
  done
  [ -n "$missing" ] || exit 0
  if [ "$SECONDS" -ge "$limit" ]; then
    echo "::notice::long jobs not seen in the queue after ${SECONDS}s, going on without: $missing"
    exit 0
  fi
  sleep "$pause"
done
