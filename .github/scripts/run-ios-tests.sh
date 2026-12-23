#!/usr/bin/env bash
# Runs ios-tests.yml on an arm64 Mac, and on an Intel Mac too when the arm64 one is still queued after
# FALLBACK_SECONDS. The first to succeed counts and the other is cancelled; fails when every started run fails.
# Needs GH_TOKEN (actions: write), GH_REPO, REF (branch), SHA and TAG (unique per call).
set -euo pipefail

FALLBACK_SECONDS="${FALLBACK_SECONDS:-30}"
POLL_SECONDS="${POLL_SECONDS:-10}"
ARM=macos-26
INTEL=macos-26-intel
arm_id=''
intel_id=''

say() { echo "$(date -u +%H:%M:%S) $*" >&2; }

# Starts the tests on Mac $1 and prints the run id, found by the run's title.
start_run() {
  local title="$TAG $1" id=''
  gh workflow run ios-tests.yml --ref "$REF" -f "runner=$1" -f "sha=$SHA" -f "title=$title" >&2 || return 1
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    id="$(gh run list --workflow=ios-tests.yml --limit 30 --json databaseId,displayTitle \
      -q "[.[] | select(.displayTitle == \"$title\")][0].databaseId // empty" || true)"
    if [[ -n "$id" ]]; then echo "$id"; return 0; fi
    sleep 3
  done
  say "Started tests on $1 but did not find the run"
  return 1
}

# "<conclusion>" when run $1 is done, else its job's status; empty when GitHub does not answer.
run_state() {
  gh run view "$1" --json status,conclusion,jobs \
    -q 'if .status == "completed" then .conclusion else (.jobs[0].status // "queued") end' || true
}

is_failed() { case "$1" in failure | cancelled | timed_out | startup_failure | action_required | stale) return 0 ;; esac; return 1; }

# Also when this job is cancelled: leave no test run behind.
cancel_unfinished() {
  local id
  for id in $arm_id $intel_id; do
    case "$(run_state "$id")" in
      success | failure | cancelled | timed_out | startup_failure) ;;
      *) say "Cancelling run $id"; gh run cancel "$id" >&2 || true ;;
    esac
  done
}
trap cancel_unfinished EXIT
trap 'exit 130' INT TERM

started=$SECONDS
arm_id="$(start_run "$ARM")"
say "arm64 tests: https://github.com/$GH_REPO/actions/runs/$arm_id"
intel_tries=0
shown=''
while true; do
  arm="$(run_state "$arm_id")"
  intel=''
  if [[ -n "$intel_id" ]]; then intel="$(run_state "$intel_id")"; fi
  if [[ "$shown" != "$arm/$intel" ]]; then
    shown="$arm/$intel"
    say "arm64: ${arm:-unknown}${intel_id:+, Intel: ${intel:-unknown}}"
  fi
  if [[ "$arm" == success ]]; then say 'Passed on arm64'; exit 0; fi
  if [[ "$intel" == success ]]; then say 'Passed on Intel'; exit 0; fi
  if is_failed "$arm" && { [[ -z "$intel_id" ]] || is_failed "$intel"; }; then
    say 'Tests failed; see the run(s) linked above'
    exit 1
  fi
  if [[ -z "$intel_id" && "$arm" == queued && $intel_tries -lt 3 ]] && ((SECONDS - started >= FALLBACK_SECONDS)); then
    intel_tries=$((intel_tries + 1))
    if intel_id="$(start_run "$INTEL")"; then
      say "No arm64 Mac yet; Intel tests: https://github.com/$GH_REPO/actions/runs/$intel_id"
    else
      intel_id=''
      say 'Intel tests not started, still waiting for arm64'
    fi
  fi
  # In the background: a signal then ends the wait at once (GitHub kills a cancelled job after 10 s).
  sleep "$POLL_SECONDS" &
  wait $!
done
