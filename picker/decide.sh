#!/usr/bin/env bash
# The runner picker's decision (docs/adr/0001).
#
#   1. A fork pull request or a deploy job goes to the fallback runner.
#   2. A forced choice (for validating a repo) is followed.
#   3. If the pool's status can't be read, the fallback.
#   4. If no pool runner is online, the fallback.
#   5. If a pool runner is idle, the pool.
#   6. Every pool runner busy: the pool (the job waits), unless overflow mode is on,
#      then the fallback.
#
# The fallback is GitHub-hosted (ubuntu-latest) for a public repo and Ubicloud for a private
# one. A repo whose visibility is unknown counts as private. The Ubicloud size is --repo-size (the
# repo's CI_FALLBACK_SIZE) when given, else the settings file's fallback_size, else
# ubicloud-standard-2; a value that isn't a Ubicloud label gives ubicloud-standard-2 and says why.
# Overflow mode comes from --repo-overflow (on|off) when given, else from the settings file
# ({"overflow": "on"}); anything unreadable counts as off.
#
# The routing plan (docs/adr/0003): --jobs names the caller's jobs, in order, as space-separated
# keys. Every key follows the run's choice, except when pool runners are idle and overflow mode is
# on: then the first k keys get the pool, k being the idle pool runners, and the rest the fallback.
# With overflow mode off every key goes to the pool, as the run does. Without --jobs the plan is {},
# and the caller counts as a one-job plan for the probes below: its one job is named "runner".
#
# Probes (docs/adr/0003): a plan with keys on the pool lists them, in order, as the probes the
# workflow queues on the pool and recheck.sh watches, whatever overflow mode says. A forced choice
# lists none, and neither does a choice of the fallback, so a fork pull request or a deploy never
# probes. The re-check's deadline is
# --repo-probe-wait (the repo's CI_PROBE_WAIT_MINUTES) when given, else the settings file's
# probe_wait_minutes, else 3; a value that isn't a whole number of minutes from 1 to 30 gives 3 and
# says why.
#
# Usage:
#   decide.sh --visibility public|private --fork true|false --deploy true|false
#             (--runners FILE | --runners-error MESSAGE)
#             [--settings FILE] [--repo-overflow on|off] [--repo-size LABEL] [--force pool|fallback]
#             [--jobs "KEY ..."] [--repo-probe-wait MINUTES]
#
# FILE is a response from GET /orgs/{org}/actions/runners. Pool runners carry the label home-wsl.
# Prints GITHUB_OUTPUT lines: choice, runner (JSON for fromJSON), pool, fallback, reason, overflow,
# fallback_size (the label and where it came from), probe_wait_minutes and probe_wait_from (the
# deadline and where it came from), plan (JSON: each key to its runner), plan_why (JSON: each key to
# why it goes there) and probes (JSON: the keys to probe, in order).
set -euo pipefail

POOL_LABEL=home-wsl
DEFAULT_SIZE=ubicloud-standard-2
DEFAULT_PROBE_WAIT=3
MINUTES='^0*([1-9]|[12][0-9]|30)$'  # the probe deadline: a whole number of minutes from 1 to 30
UBICLOUD_LABEL='^ubicloud-[a-z0-9]+(-[a-z0-9]+)*$'
visibility='' fork=false deploy=false runners='' runners_error='' settings=''
repo_overflow='' repo_size='' force='' jobs='' repo_probe_wait='' probe_plan=false

while [ $# -gt 0 ]; do
  case $1 in
    --visibility) visibility=$2 ;;
    --fork) fork=$2 ;;
    --deploy) deploy=$2 ;;
    --runners) runners=$2 ;;
    --runners-error) runners_error=$2 ;;
    --settings) settings=$2 ;;
    --repo-overflow) repo_overflow=$2 ;;
    --repo-size) repo_size=$2 ;;
    --force) force=$2 ;;
    --jobs) jobs=$2 ;;
    --repo-probe-wait) repo_probe_wait=$2 ;;
    *) echo "decide.sh: unknown argument $1" >&2; exit 2 ;;
  esac
  shift 2
done
case $force in ''|pool|fallback) ;; *) echo "decide.sh: --force must be pool or fallback, not '$force'" >&2; exit 2 ;; esac

# The plan's keys: job keys as GitHub allows them, each once. GitHub reads keys without regard to case,
# so Lint and lint are the same key. A bad key is the caller's mistake: refuse it.
read -r -d '' -a keys <<<"$jobs" || true
declare -A seen=()
for key in ${keys[@]+"${keys[@]}"}; do
  if ! [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_-]*$ ]]; then
    echo "decide.sh: --jobs key '$key' isn't a job key (a letter or _, then letters, digits, - or _)" >&2; exit 2
  fi
  if [ -n "${seen[${key,,}]:-}" ]; then echo "decide.sh: --jobs names '$key' twice (keys ignore case)" >&2; exit 2; fi
  seen[${key,,}]=1
done

# ci-shared's settings file, if it's JSON. Missing or not JSON: unreadable.
settings_ok=false
if [ -n "$settings" ] && [ -r "$settings" ] && jq -e 'type == "object"' "$settings" >/dev/null 2>&1; then
  settings_ok=true
fi

# A private repo's Ubicloud size: the repo's, else ci-shared's, else the built-in one.
size_from=built-in
if [ -n "$repo_size" ]; then
  if [[ "$repo_size" =~ $UBICLOUD_LABEL ]]; then size=$repo_size; size_from=repo
  else size=$DEFAULT_SIZE; size_from="built-in; the repo's CI_FALLBACK_SIZE '$repo_size' isn't a Ubicloud label"; fi
elif ! $settings_ok; then
  size=$DEFAULT_SIZE; size_from="built-in; ci-shared's settings unreadable"
else
  central=$(jq -r 'if has("fallback_size") then (.fallback_size | tostring) else empty end' "$settings")
  if [ -z "$central" ]; then size=$DEFAULT_SIZE
  elif [[ "$central" =~ $UBICLOUD_LABEL ]]; then size=$central; size_from=ci-shared
  else size=$DEFAULT_SIZE; size_from="built-in; ci-shared's fallback_size '${central:0:40}' isn't a Ubicloud label"; fi
fi

# The re-check's deadline for probes to start: the repo's, else ci-shared's, else the built-in one.
not_minutes="isn't a whole number of minutes from 1 to 30"
probe_wait=$DEFAULT_PROBE_WAIT probe_wait_from=built-in
if [ -n "$repo_probe_wait" ]; then
  if [[ "$repo_probe_wait" =~ $MINUTES ]]; then probe_wait=$((10#$repo_probe_wait)); probe_wait_from=repo
  else probe_wait_from="built-in; the repo's CI_PROBE_WAIT_MINUTES '${repo_probe_wait:0:40}' $not_minutes"; fi
elif ! $settings_ok; then
  probe_wait_from="built-in; ci-shared's settings unreadable"
else
  central=$(jq -r 'if has("probe_wait_minutes") then (.probe_wait_minutes | tostring) else empty end' "$settings")
  if [ -z "$central" ]; then :
  elif [[ "$central" =~ $MINUTES ]]; then probe_wait=$((10#$central)); probe_wait_from=ci-shared
  else probe_wait_from="built-in; ci-shared's probe_wait_minutes '${central:0:40}' $not_minutes"; fi
fi

pool_runner="[\"self-hosted\",\"$POOL_LABEL\"]"
if [ "$visibility" = public ]; then
  fallback_runner='"ubuntu-latest"'; fallback_name='GitHub-hosted ubuntu-latest'
  size_line="ubuntu-latest (public repo)"
else
  fallback_runner="\"$size\""; fallback_name="$size ($size_from)"
  size_line="$size ($size_from)"
fi

# Overflow mode: the repo's override, else ci-shared's settings file, else off.
case $repo_overflow in
  on|off) overflow=$repo_overflow; overflow_from=repo ;;
  *)
    overflow=off; overflow_from=ci-shared
    if $settings_ok; then
      value=$(jq -r '.overflow // empty' "$settings" 2>/dev/null || true)
      if [ "$value" = on ]; then overflow=on
      elif [ "$value" != off ]; then overflow_from="ci-shared, unreadable"
      fi
    else
      overflow_from="ci-shared, unreadable"
    fi ;;
esac

choose() { # choose pool|fallback REASON [POOL_KEYS POOL_WHY FALLBACK_WHY]
  # The plan: the first POOL_KEYS keys to the pool, the rest to the fallback. By default every key
  # follows the run's choice, for the run's reason.
  local pool_keys=${3:-} pool_why=${4:-$2} fallback_why=${5:-$2} probe=0 one_job=false
  if [ -z "$pool_keys" ]; then
    if [ "$1" = pool ]; then pool_keys=${#keys[@]}; else pool_keys=0; fi
  fi
  echo "choice=$1"
  if [ "$1" = pool ]; then echo "runner=$pool_runner"; echo "pool=true"
  else echo "runner=$fallback_runner"; echo "pool=false"; fi
  echo "fallback=$fallback_runner"
  echo "overflow=$overflow"
  echo "fallback_size=$size_line"
  echo "probe_wait_minutes=$probe_wait"
  echo "probe_wait_from=$probe_wait_from"
  echo "reason=$2"
  # Probes for the pool keys the picker chose itself; a forced choice is final at pick time.
  # Without --jobs, the one job probed is the one that reads the runner output.
  if $probe_plan; then
    probe=$pool_keys
    if [ "${#keys[@]}" -eq 0 ] && [ "$1" = pool ]; then one_job=true; fi
  fi
  printf '%s\n' ${keys[@]+"${keys[@]}"} | jq -crRn \
    --argjson k "$pool_keys" --argjson pool "$pool_runner" --argjson fallback "$fallback_runner" \
    --argjson probe "$probe" --argjson one_job "$one_job" \
    --arg pool_why "$pool_why" --arg fallback_why "$fallback_why" '
      [inputs | select(length > 0)] | to_entries
      | (map({key: .value, value: (if .key < $k then $pool else $fallback end)}) | from_entries | "plan=\(tojson)"),
        (map({key: .value, value: (if .key < $k then $pool_why else $fallback_why end)}) | from_entries | "plan_why=\(tojson)"),
        (if $one_job then ["runner"] else map(select(.key < $probe) | .value) end | "probes=\(tojson)")'
  exit 0
}
to_fallback() { choose fallback "$1; fallback is $fallback_name"; }

[ "$fork" = true ] && to_fallback "a pull request from a fork never runs on the pool"
[ "$deploy" = true ] && to_fallback "a deploy job never runs on the pool"
[ "$force" = fallback ] && to_fallback "forced onto the fallback by the caller"
[ "$force" = pool ] && choose pool "forced onto the pool by the caller (waits for a pool runner)"
probe_plan=true

# Pool status from the runner-list response.
if [ -n "$runners_error" ]; then
  to_fallback "couldn't read the pool's status ($runners_error)"
fi
if ! counts=$(jq -er --arg label "$POOL_LABEL" '
      [.runners[] | select(any(.labels[]; .name == $label)) | select(.status == "online")]
      | "\(length) \(map(select(.busy | not)) | length)"' "$runners" 2>/dev/null); then
  message=$(jq -r '.message // empty' "$runners" 2>/dev/null || true)
  [ -n "$message" ] || message="the response is not a runner list"
  to_fallback "couldn't read the pool's status ($message)"
fi
read -r online idle <<<"$counts"
registered=$(jq --arg label "$POOL_LABEL" '[.runners[] | select(any(.labels[]; .name == $label))] | length' "$runners")

[ "$online" -eq 0 ] && to_fallback "the pool is offline (0 of $registered pool runners online)"
if [ "$idle" -gt 0 ] && [ "$overflow" = on ]; then
  choose pool "$idle of $online pool runners idle" "$idle" \
    "one of the $idle idle pool runners (of $online online)" \
    "$idle of $online pool runners idle and overflow mode on ($overflow_from), so only the first $idle jobs get the pool; fallback is $fallback_name"
fi
[ "$idle" -gt 0 ] && choose pool "$idle of $online pool runners idle" "" \
  "$idle of $online pool runners idle; with overflow mode off ($overflow_from), every job goes to the pool and waits for a runner if none is free"
if [ "$overflow" = on ]; then
  to_fallback "all $online pool runners busy and overflow mode on ($overflow_from)"
fi
choose pool "all $online pool runners busy; the job waits for one (overflow mode off ($overflow_from))"
