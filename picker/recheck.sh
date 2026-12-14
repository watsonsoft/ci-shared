#!/usr/bin/env bash
# The runner picker's re-check (docs/adr/0003): which of the plan's pool keys keep the pool, given
# this run's job states.
#
# The pick queues a probe on the pool for each key in its probes list, in the caller's order. A
# probe has started when its job is in progress, or completed on a runner. If p of the n probes have
# started, the first p keys in probes keep the pool and the rest move to the fallback: a started
# probe proves a free runner, and any runner can take any job. When no probe has started, the run's
# own choice (runner, pool, choice) moves to the fallback too. When the job states can't be read,
# the plan stands as picked and a warning says why.
#
# The workflow calls this on every poll until it prints settled=true or the deadline
# (probe_wait_minutes in the decision) passes; the last output is the answer.
#
# Usage:
#   recheck.sh --decision FILE --probe-id ID [--states FILE | --states-error MESSAGE]
#
# The decision FILE is decide.sh's output. Probes are the jobs named "Probe KEY (ID)", with any
# "CALLER / " prefix GitHub adds in a reusable workflow; ID tells this picker call's probes from
# another's in the same run. The states FILE is a response from GET
# /repos/{repo}/actions/runs/{run_id}/attempts/{attempt}/jobs ({"jobs": [...]}, pages joined). With
# no probes, no states are needed.
# Prints the decision's GITHUB_OUTPUT lines as re-checked, then started (probes started), settled
# (true when nothing more can change), recheck (what the re-check found, for the summary; empty
# with no probes or unreadable states) and warning (empty unless the states were unreadable).
set -euo pipefail

decision='' probe_id='' states='' states_error='' have_states=false
while [ $# -gt 0 ]; do
  case $1 in
    --decision) decision=$2 ;;
    --probe-id) probe_id=$2 ;;
    --states) states=$2; have_states=true ;;
    --states-error) states_error=$2; have_states=true ;;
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
  $have_states || { echo "recheck.sh: the decision has probes; give --states or --states-error" >&2; exit 2; }
  if [ -z "$states_error" ] && ! jq -e '.jobs | type == "array"' "$states" >/dev/null 2>&1; then
    states_error=$(jq -r '.message // empty' "$states" 2>/dev/null || true)
    [ -n "$states_error" ] || states_error="the response is not a job list"
  fi
  if [ -n "$states_error" ]; then
    warning="couldn't read this run's job states ($states_error), so the plan stands as picked"
  else
    started=$(jq -r --argjson probes "$probes" --arg id "$probe_id" '
        [.jobs[] | select(.status == "in_progress" or (.status == "completed" and (.runner_name // "") != ""))
                 | .name | sub("^.* / "; "")] as $running
        | [$probes[] | select(("Probe \(.) (\($id))") as $name | $running | index($name))] | length' "$states")
    moved=$(jq -c --argjson p "$started" '.[$p:]' <<<"$probes")
    if [ "$started" -eq "$n" ]; then
      recheck="$n of $n probes started, so the plan stands"
    else
      settled=false
      names=$(jq -r 'map("`\(.)`") | if length == 1 then .[0] else "\(.[:-1] | join(", ")) and \(.[-1])" end' <<<"$moved")
      recheck="$started of $n probes started within $minutes minutes, so ${names//\`/} moved to the fallback"
      why="only $started of $n probes started within $minutes minutes; fallback is $fallback_size"
      plan=$(jq -c --argjson moved "$moved" --argjson fallback "$fallback" \
        'with_entries(if (.key as $k | $moved | index($k)) then .value = $fallback else . end)' <<<"$plan")
      plan_why=$(jq -c --argjson moved "$moved" --arg why "$why" \
        'with_entries(if (.key as $k | $moved | index($k)) then .value = $why else . end)' <<<"$plan_why")
      if [ "$started" -eq 0 ]; then
        choice=fallback runner=$fallback pool=false
        reason="$reason at the pick, but none of the $n probes started within $minutes minutes; fallback is $fallback_size"
      else
        count=$(( n - started )); jobs_word='jobs'; [ "$count" -eq 1 ] && jobs_word='job'
        reason="$reason; the re-check moved $count $jobs_word to the fallback ($started of $n probes started within $minutes minutes)"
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
