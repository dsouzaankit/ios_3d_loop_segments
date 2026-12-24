#!/usr/bin/env bash
# Runs ios-tests.yml on an arm64 Mac, and on an Intel Mac too when the arm64 one is still queued after
# FALLBACK_SECONDS. The first to succeed counts, and only then is the other cancelled; fails when every started
# run fails. A run that GitHub drops because no Mac was free for 15 minutes goes back in the queue.
# Same rules as Wait-ForFirstIpaRun in deploy.ps1: change both.
# Needs GH_TOKEN (actions: write), GH_REPO, REF (branch), SHA and TAG (unique per call).
set -euo pipefail

FALLBACK_SECONDS="${FALLBACK_SECONDS:-30}"
POLL_SECONDS="${POLL_SECONDS:-10}"
LIMIT_SECONDS="${LIMIT_SECONDS:-3600}"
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

# "<conclusion>" when run $1 is done ("dropped": it failed without any step, so it never had a Mac), else its
# job's status; empty when GitHub does not answer.
run_state() {
  gh run view "$1" --json status,conclusion,jobs \
    -q 'if .status != "completed" then (.jobs[0].status // "queued")
        elif .conclusion == "failure" and ((.jobs[0].steps // []) | length) == 0 then "dropped"
        else .conclusion end' || true
}

requeue_errors=0
# Puts dropped run $1 ($2: its Mac) back in the queue and prints its new state.
requeue() {
  say "No $2 Mac for 15 minutes, GitHub dropped the run: back in the queue"
  if gh run rerun "$1" >&2; then echo queued; return; fi
  if ((requeue_errors < 5)); then echo ''; else echo failure; fi
}

is_failed() { case "$1" in failure | cancelled | timed_out | startup_failure | action_required | stale) return 0 ;; esac; return 1; }

is_lost() { [[ "$1" == dropped ]] || is_failed "$1"; }

# Also when this job is cancelled: leave no test run behind.
cancel_unfinished() {
  local id state
  for id in $arm_id $intel_id; do
    state="$(run_state "$id")"
    if [[ "$state" == success || "$state" == dropped ]] || is_failed "$state"; then continue; fi
    say "Cancelling run $id"
    gh run cancel "$id" >&2 || true
  done
}
trap cancel_unfinished EXIT
trap 'exit 130' INT TERM

started=$SECONDS
arm_id="$(start_run "$ARM")"
say "arm64 tests: https://github.com/$GH_REPO/actions/runs/$arm_id"
intel_tries=0
shown=''
while ((SECONDS - started < LIMIT_SECONDS)); do
  arm="$(run_state "$arm_id")"
  intel=''
  if [[ -n "$intel_id" ]]; then intel="$(run_state "$intel_id")"; fi
  if [[ "$shown" != "$arm/$intel" ]]; then
    shown="$arm/$intel"
    say "arm64: ${arm:-unknown}${intel_id:+, Intel: ${intel:-unknown}}"
  fi
  if [[ "$arm" == success ]]; then say 'Passed on arm64'; exit 0; fi
  if [[ "$intel" == success ]]; then say 'Passed on Intel'; exit 0; fi
  # Not when the other one really failed: the code is at fault then, not the queue.
  if [[ "$arm" == dropped ]] && ! is_failed "$intel"; then
    arm="$(requeue "$arm_id" arm64)"
    if [[ -z "$arm" ]]; then requeue_errors=$((requeue_errors + 1)); fi
  fi
  if [[ "$intel" == dropped ]] && ! is_failed "$arm"; then
    intel="$(requeue "$intel_id" Intel)"
    if [[ -z "$intel" ]]; then requeue_errors=$((requeue_errors + 1)); fi
  fi
  if is_lost "$arm" && { [[ -z "$intel_id" ]] || is_lost "$intel"; }; then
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
say "No tests finished within $((LIMIT_SECONDS / 60)) minutes"
exit 1
