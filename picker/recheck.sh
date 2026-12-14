#!/usr/bin/env bash
# The runner picker's re-check (docs/adr/0003): which of the plan's pool keys keep the pool, given
# the probe run's job states.
#
# The pick starts a probe run (ci-shared's probe.yml) holding one probe on the pool for each key in
# its probes list, in the caller's order. A probe has started when its job is in progress, or
# completed on a runner. If p of the n probes have started, the first p keys in probes keep the pool
# and the rest move to the fallback: a started probe proves a free runner, and any runner can take
# any job. When no probe has started, the run's own choice (runner, pool, choice) moves to the
# fallback too. A caller without jobs is a one-job plan: its one probe, "runner", has no plan entry,
# so only runner, pool, choice and reason move.
#
# With overflow mode off, a late probe moves its key only if a fresh runner list shows the pool
# offline (no pool runner online). A pool that is online but busy is waited for: the late keys stay
# on the pool. Without a runner list yet, the plan stands and nothing is settled; with one that can't
# be read, the plan stands and a warning says why. Overflow mode on reads no runner list.
#
# When the probe run couldn't be started, or its job states can't be read, the plan
# stands as picked and a warning says why. So it does, unsettled, while the probe run has no jobs: one
# still without them at the deadline failed at startup.
#
# The workflow calls this on every poll until it prints settled=true or the deadline
# (probe_wait_minutes in the decision) passes. With overflow mode off and probes still late at the
# deadline, it calls once more with the runner list. The last output is the answer.
#
# Usage:
#   recheck.sh --decision FILE --probe-id ID
#              [--states FILE | --states-error MESSAGE | --probe-run-error MESSAGE]
#              [--runners FILE | --runners-error MESSAGE]
#
# The decision FILE is decide.sh's output. Probes are the jobs named "Probe KEY (ID)"; ID is this
# picker call's probe id, which also names its probe run. The states FILE is a response from GET
# /repos/{repo}/actions/runs/{run_id}/jobs for the probe run ({"jobs": [...]}, pages joined), or
# {"jobs": []} while the run isn't listed yet. With no probes, no states are needed. The runners FILE is
# a response from GET /orgs/{org}/actions/runners, as for decide.sh.
# Prints the decision's GITHUB_OUTPUT lines as re-checked, then started (probes started), settled
# (true when nothing more can change), recheck (what the re-check found, for the summary; empty
# with no probes or a warning) and warning (empty unless the probe run couldn't be started or read, has
# no jobs, or the runner list couldn't be read).
set -euo pipefail

POOL_LABEL=home-wsl  # as in decide.sh
decision='' probe_id='' states='' states_error='' probe_run_error='' have_states=false
runners='' runners_error=''
while [ $# -gt 0 ]; do
  case $1 in
    --decision) decision=$2 ;;
    --probe-id) probe_id=$2 ;;
    --states) states=$2; have_states=true ;;
    --states-error) states_error=$2; have_states=true ;;
    --probe-run-error) probe_run_error=$2; have_states=true ;;
    --runners) runners=$2 ;;
    --runners-error) runners_error=$2 ;;
    *) echo "recheck.sh: unknown argument $1" >&2; exit 2 ;;
  esac
  shift 2
done
[ -r "$decision" ] || { echo "recheck.sh: --decision must name decide.sh's output" >&2; exit 2; }

declare -A d=()
while IFS= read -r line; do d[${line%%=*}]=${line#*=}; done < "$decision"
choice=${d[choice]:-} runner=${d[runner]:-} pool=${d[pool]:-} fallback=${d[fallback]:-}
reason=${d[reason]:-} plan=${d[plan]:-"{}"} plan_why=${d[plan_why]:-"{}"} probes=${d[probes]:-"[]"}
minutes=${d[probe_wait_minutes]:-} fallback_size=${d[fallback_size]:-}
n=$(jq -r 'length' <<<"$probes")

started=0 settled=true recheck='' warning=''
if [ "$n" -gt 0 ]; then
  $have_states || { echo "recheck.sh: the decision has probes; give --states, --states-error or --probe-run-error" >&2; exit 2; }
  if [ -z "$probe_run_error" ] && [ -z "$states_error" ] && ! jq -e '.jobs | type == "array"' "$states" >/dev/null 2>&1; then
    states_error=$(jq -r '.message // empty' "$states" 2>/dev/null || true)
    [ -n "$states_error" ] || states_error="the response is not a job list"
  fi
  if [ -n "$probe_run_error" ]; then
    warning="couldn't start the probe run ($probe_run_error), so the plan stands as picked"
  elif [ -n "$states_error" ]; then
    warning="couldn't read the probe run's job states ($states_error), so the plan stands as picked"
  elif jq -e '.jobs | length == 0' "$states" >/dev/null; then
    # Jobs may still appear, so this isn't settled.
    settled=false
    warning="the probe run has no jobs (it may have failed at startup), so the plan stands as picked"
  else
    started=$(jq -r --argjson probes "$probes" --arg id "$probe_id" '
        [.jobs[] | select(.status == "in_progress" or (.status == "completed" and (.runner_name // "") != ""))
                 | .name] as $running
        | [$probes[] | select(("Probe \(.) (\($id))") as $name | $running | index($name))] | length' "$states")
    moved=$(jq -c --argjson p "$started" '.[$p:]' <<<"$probes")
    names=$(jq -r 'if length < 2 then .[0] // "" else "\(.[:-1] | join(", ")) and \(.[-1])" end' <<<"$moved")
    count=$(( n - started ))
    probes_word='probes'; [ "$n" -ne 1 ] || probes_word='probe'
    so_far="$started of $n $probes_word started within $minutes minutes"
    move=false offline=''
    if [ "$count" -eq 0 ]; then
      recheck="$n of $n $probes_word started, so the plan stands"
    elif [ "${d[overflow]:-}" != off ]; then
      move=true settled=false
    elif [ -n "$runners_error" ]; then
      :
    elif [ -z "$runners" ]; then
      settled=false
    elif ! counts=$(jq -er --arg label "$POOL_LABEL" '
          [.runners[] | select(any(.labels[]; .name == $label))]
          | "\(map(select(.status == "online")) | length) \(length)"' "$runners" 2>/dev/null); then
      runners_error=$(jq -r '.message // empty' "$runners" 2>/dev/null || true)
      [ -n "$runners_error" ] || runners_error="the response is not a runner list"
    else
      read -r online registered <<<"$counts"
      if [ "$online" -eq 0 ]; then
        move=true offline=" and the pool is offline (0 of $registered pool runners online)"
      else
        stay="stays on the pool and waits"; [ "$count" -eq 1 ] || stay="stay on the pool and wait"
        recheck="$so_far, but the pool is online, so $names $stay for a runner (overflow mode off)"
      fi
    fi
    [ -z "$runners_error" ] || [ "$count" -eq 0 ] || \
      warning="couldn't read a fresh runner list ($runners_error), so the plan stands as picked"
    if $move; then
      recheck="$so_far$offline, so $names moved to the fallback"
      why="only $so_far$offline; fallback is $fallback_size"
      plan=$(jq -c --argjson moved "$moved" --argjson fallback "$fallback" \
        'with_entries(if (.key as $k | $moved | index($k)) then .value = $fallback else . end)' <<<"$plan")
      plan_why=$(jq -c --argjson moved "$moved" --arg why "$why" \
        'with_entries(if (.key as $k | $moved | index($k)) then .value = $why else . end)' <<<"$plan_why")
      if [ "$started" -eq 0 ]; then
        choice=fallback runner=$fallback pool=false
        none="none of the $n probes started"; [ "$n" -ne 1 ] || none="its probe didn't start"
        reason="$reason at the pick, but $none within $minutes minutes$offline; fallback is $fallback_size"
      else
        jobs_word='jobs'; [ "$count" -eq 1 ] && jobs_word='job'
        reason="$reason; the re-check moved $count $jobs_word to the fallback ($so_far$offline)"
      fi
    fi
  fi
fi

echo "choice=$choice"
echo "runner=$runner"
echo "pool=$pool"
echo "fallback=$fallback"
echo "overflow=${d[overflow]:-}"
echo "fallback_size=$fallback_size"
echo "probe_wait_minutes=$minutes"
echo "probe_wait_from=${d[probe_wait_from]:-}"
echo "reason=$reason"
echo "plan=$plan"
echo "plan_why=$plan_why"
echo "started=$started"
echo "settled=$settled"
echo "recheck=$recheck"
echo "warning=$warning"
