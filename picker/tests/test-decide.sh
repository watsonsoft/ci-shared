#!/usr/bin/env bash
# Seam 2: the runner picker's decision, run against saved runner-list responses.
# Each case gives decide.sh what a job would see and checks where the job goes and why.
# Usage: picker/tests/test-decide.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
decide=$here/../decide.sh
R=$here/responses
S=$here/settings

POOL='["self-hosted","home-wsl"]'
GITHUB='"ubuntu-latest"'
UBICLOUD='"ubicloud-standard-2"'

pass=0 fail=0

# check NAME EXPECTED_RUNNER REASON_SUBSTRING -- decide.sh arguments...
check() {
  local name=$1 want=$2 why=$3; shift 4
  local out runner reason
  out=$("$decide" "$@" 2>&1)
  runner=$(sed -n 's/^runner=//p' <<<"$out")
  reason=$(sed -n 's/^reason=//p' <<<"$out")
  if [ "$runner" = "$want" ] && [[ "$reason" == *"$why"* ]]; then
    pass=$((pass + 1)); echo "ok   $name"
  else
    fail=$((fail + 1))
    echo "FAIL $name"
    echo "     want runner $want, reason containing \"$why\""
    echo "     got  runner $runner, reason \"$reason\""
    sed 's/^/     | /' <<<"$out"
  fi
}

pub=(--visibility public --fork false --deploy false)
priv=(--visibility private --fork false --deploy false)

echo "# Idle pool"
check "public, idle pool -> pool"                 "$POOL" "2 of 6 pool runners idle" -- "${pub[@]}"  --runners "$R/idle.json"
check "private, idle pool -> pool"                "$POOL" "idle"                     -- "${priv[@]}" --runners "$R/idle.json"
check "idle pool, overflow on -> pool"            "$POOL" "idle"                     -- "${pub[@]}"  --runners "$R/idle.json" --settings "$S/overflow-on.json"

echo "# All busy"
check "public, all busy, overflow off -> pool (waits)"  "$POOL"     "waits"           -- "${pub[@]}"  --runners "$R/all-busy.json" --settings "$S/overflow-off.json"
check "private, all busy, overflow off -> pool (waits)" "$POOL"     "waits"           -- "${priv[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-off.json"
check "public, all busy, overflow on -> GitHub-hosted"  "$GITHUB"   "overflow mode"   -- "${pub[@]}"  --runners "$R/all-busy.json" --settings "$S/overflow-on.json"
check "private, all busy, overflow on -> Ubicloud"      "$UBICLOUD" "overflow mode"   -- "${priv[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-on.json"
check "busy online runners, rest offline, overflow off -> pool" "$POOL" "waits"       -- "${pub[@]}"  --runners "$R/busy-and-offline.json"
check "all busy, no settings given -> pool (off)"       "$POOL"     "waits"           -- "${pub[@]}"  --runners "$R/all-busy.json"

echo "# Overflow setting unreadable or overridden"
check "all busy, settings not JSON -> off -> pool"      "$POOL"     "waits"           -- "${pub[@]}"  --runners "$R/all-busy.json" --settings "$S/not-json.txt"
check "all busy, settings garbled -> off -> pool"       "$POOL"     "waits"           -- "${pub[@]}"  --runners "$R/all-busy.json" --settings "$S/overflow-garbled.json"
check "all busy, settings file missing -> off -> pool"  "$POOL"     "waits"           -- "${pub[@]}"  --runners "$R/all-busy.json" --settings "$S/does-not-exist.json"
check "all busy, org off, repo on -> fallback"          "$GITHUB"   "overflow mode on (repo)" -- "${pub[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-off.json" --repo-overflow on
check "all busy, org on, repo off -> pool"              "$POOL"     "overflow mode off (repo)" -- "${pub[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-on.json" --repo-overflow off
check "all busy, org on, repo blank -> fallback"        "$GITHUB"   "overflow mode on (ci-shared)" -- "${pub[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-on.json" --repo-overflow ""

echo "# Offline pool"
check "public, pool offline -> GitHub-hosted"           "$GITHUB"   "offline"         -- "${pub[@]}"  --runners "$R/offline.json"
check "private, pool offline -> Ubicloud"               "$UBICLOUD" "offline"         -- "${priv[@]}" --runners "$R/offline.json"
check "private, pool offline, overflow on -> Ubicloud"  "$UBICLOUD" "offline"         -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/overflow-on.json"
check "private, no runners registered -> Ubicloud"      "$UBICLOUD" "offline"         -- "${priv[@]}" --runners "$R/no-runners.json"
check "only non-pool runners online -> fallback"        "$GITHUB"   "offline"         -- "${pub[@]}"  --runners "$R/only-other-runners.json"
check "visibility missing -> treated as private"        "$UBICLOUD" "offline"         -- --visibility "" --fork false --deploy false --runners "$R/offline.json"

echo "# Fallback size: the repo's CI_FALLBACK_SIZE, else ci-shared's fallback_size, else ubicloud-standard-2"
U8='"ubicloud-standard-8"' U4='"ubicloud-standard-4"'
check "private, offline, central size 8 -> 8"            "$U8"       "ubicloud-standard-8 (ci-shared)" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-8.json"
check "private, overflow on, all busy, central 8 -> 8"   "$U8"       "overflow mode on"  -- "${priv[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-on-size-8.json"
check "private, central 8, repo 4 -> 4"                  "$U4"       "ubicloud-standard-4 (repo)" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-8.json" --repo-size ubicloud-standard-4
check "private, central 8, repo blank -> 8"              "$U8"       "(ci-shared)"     -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-8.json" --repo-size ""
check "private, no central size, repo 4 -> 4"            "$U4"       "(repo)"          -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/overflow-off.json" --repo-size ubicloud-standard-4
check "private, no central size -> built-in 2"           "$UBICLOUD" "ubicloud-standard-2 (built-in)" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/overflow-off.json"
check "private, settings unreadable -> built-in 2"       "$UBICLOUD" "ci-shared's settings unreadable" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/not-json.txt"
check "private, settings missing -> built-in 2"          "$UBICLOUD" "ci-shared's settings unreadable" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/does-not-exist.json"
check "private, central size invalid -> built-in, why"   "$UBICLOUD" "isn't a Ubicloud label" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-invalid.json"
check "private, central size a number -> built-in"       "$UBICLOUD" "isn't a Ubicloud label" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-number.json"
check "private, central size ubuntu-latest -> built-in"  "$UBICLOUD" "isn't a Ubicloud label" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-not-ubicloud.json"
check "private, repo size invalid -> built-in, why"      "$UBICLOUD" "CI_FALLBACK_SIZE 'big' isn't a Ubicloud label" -- "${priv[@]}" --runners "$R/offline.json" --settings "$S/size-8.json" --repo-size big
check "public, central 8 and repo 4 -> GitHub-hosted"    "$GITHUB"   "offline"         -- "${pub[@]}"  --runners "$R/offline.json" --settings "$S/size-8.json" --repo-size ubicloud-standard-4
check "private deploy, central 8 -> 8"                   "$U8"       "deploy"          -- --visibility private --fork false --deploy true --runners "$R/idle.json" --settings "$S/size-8.json"
check "private, idle pool, central 8 -> pool"            "$POOL"     "idle"            -- "${priv[@]}" --runners "$R/idle.json" --settings "$S/size-8.json"

echo "# API errors"
check "public, bad credentials -> GitHub-hosted"        "$GITHUB"   "couldn't read the pool" -- "${pub[@]}"  --runners "$R/bad-credentials.json"
check "private, forbidden -> Ubicloud"                  "$UBICLOUD" "couldn't read the pool" -- "${priv[@]}" --runners "$R/forbidden.json"
check "response not JSON -> fallback"                   "$GITHUB"   "couldn't read the pool" -- "${pub[@]}"  --runners "$R/not-json.txt"
check "gh api failed -> fallback, says why"             "$UBICLOUD" "HTTP 502"        -- "${priv[@]}" --runners-error "gh: HTTP 502"
check "no token -> fallback"                            "$GITHUB"   "RUNNER_STATUS_TOKEN" -- "${pub[@]}" --runners-error "RUNNER_STATUS_TOKEN isn't set in this repo"

echo "# Fork pull requests and deploy jobs never use the pool"
check "public fork PR, idle pool -> GitHub-hosted"      "$GITHUB"   "fork"            -- --visibility public  --fork true --deploy false --runners "$R/idle.json"
check "private fork PR, idle pool -> Ubicloud"          "$UBICLOUD" "fork"            -- --visibility private --fork true --deploy false --runners "$R/idle.json"
check "fork PR forced onto the pool -> still fallback"  "$GITHUB"   "fork"            -- --visibility public  --fork true --deploy false --runners "$R/idle.json" --force pool
check "public deploy, idle pool -> GitHub-hosted"       "$GITHUB"   "deploy"          -- --visibility public  --fork false --deploy true --runners "$R/idle.json"
check "private deploy, idle pool -> Ubicloud size"      '"ubicloud-standard-4"' "deploy" -- --visibility private --fork false --deploy true --runners "$R/idle.json" --repo-size ubicloud-standard-4
check "deploy forced onto the pool -> still fallback"   "$UBICLOUD" "deploy"          -- --visibility private --fork false --deploy true --runners "$R/idle.json" --force pool

echo "# Forced choices (for validating a repo)"
check "forced fallback, idle pool -> fallback"          "$UBICLOUD" "forced"          -- "${priv[@]}" --runners "$R/idle.json" --force fallback
check "forced pool, pool offline -> pool (waits)"       "$POOL"     "forced"          -- "${pub[@]}"  --runners "$R/offline.json" --force pool
check "forced pool, no status read -> pool"             "$POOL"     "forced"          -- "${pub[@]}"  --runners-error "RUNNER_STATUS_TOKEN isn't set in this repo" --force pool

echo "# Routing plan: --jobs names the caller's jobs in order; plan maps each to a runner"
# check_plan NAME EXPECTED_PLAN_JSON WHY_KEY WHY_SUBSTRING -- decide.sh arguments...
# Compares the plan as JSON, and checks the reason given for one key.
check_plan() {
  local name=$1 want=$2 key=$3 why=$4; shift 5
  local out plan reason
  out=$("$decide" "$@" 2>&1)
  plan=$(sed -n 's/^plan=//p' <<<"$out")
  reason=$(sed -n 's/^plan_why=//p' <<<"$out" | jq -r --arg k "$key" '.[$k] // empty' 2>/dev/null)
  if jq -en --argjson got "${plan:-null}" --argjson want "$want" '$got == $want' >/dev/null 2>&1 \
     && [[ "$reason" == *"$why"* ]]; then
    pass=$((pass + 1)); echo "ok   $name"
  else
    fail=$((fail + 1))
    echo "FAIL $name"
    echo "     want plan $want, $key's reason containing \"$why\""
    echo "     got  plan $plan, $key's reason \"$reason\""
    sed 's/^/     | /' <<<"$out"
  fi
}
P=$POOL G=$GITHUB U=$UBICLOUD
check_plan "overflow on, 2 idle, 3 jobs -> first 2 pool, third GitHub-hosted" \
  "{\"lint\":$P,\"unit\":$P,\"e2e\":$G}" e2e "2 of 6 pool runners idle and overflow mode on" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "lint unit e2e"
check_plan "overflow on, 2 idle, caller order kept" \
  "{\"e2e\":$P,\"lint\":$P,\"unit\":$U}" e2e "idle pool runner" \
  -- "${priv[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "e2e lint unit"
check_plan "overflow on, 2 idle, 2 jobs -> both pool" \
  "{\"a\":$P,\"b\":$P}" b "idle pool runner" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "a b"
check_plan "overflow on, all busy -> every job fallback" \
  "{\"a\":$U,\"b\":$U}" a "overflow mode on" \
  -- "${priv[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-on.json" --jobs "a b"
check_plan "overflow off, 2 idle, 3 jobs -> every job pool" \
  "{\"a\":$P,\"b\":$P,\"c\":$P}" c "overflow mode off" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-off.json" --jobs "a b c"
check_plan "overflow off, all busy -> every job pool (waits)" \
  "{\"a\":$P,\"b\":$P}" b "waits" \
  -- "${pub[@]}" --runners "$R/all-busy.json" --settings "$S/overflow-off.json" --jobs "a b"
check_plan "repo overflow on overrides central off -> split" \
  "{\"a\":$P,\"b\":$P,\"c\":$G}" c "overflow mode on (repo)" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-off.json" --repo-overflow on --jobs "a b c"
check_plan "forced fallback -> every job fallback" \
  "{\"a\":$U,\"b\":$U}" b "forced onto the fallback" \
  -- "${priv[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --force fallback --jobs "a b"
check_plan "forced pool, overflow on, 2 idle -> every job pool" \
  "{\"a\":$P,\"b\":$P,\"c\":$P}" c "forced onto the pool" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --force pool --jobs "a b c"
check_plan "fork pull request -> every job fallback" \
  "{\"a\":$G,\"b\":$G}" a "fork" \
  -- --visibility public --fork true --deploy false --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "a b"
check_plan "deploy -> every job fallback" \
  "{\"a\":$U,\"b\":$U}" b "deploy" \
  -- --visibility private --fork false --deploy true --runners "$R/idle.json" --force pool --jobs "a b"
check_plan "pool offline -> every job fallback" \
  "{\"a\":$G,\"b\":$G}" b "offline" \
  -- "${pub[@]}" --runners "$R/offline.json" --settings "$S/overflow-off.json" --jobs "a b"
check_plan "status unreadable (API error) -> every job fallback" \
  "{\"a\":$U,\"b\":$U}" a "couldn't read the pool" \
  -- "${priv[@]}" --runners "$R/forbidden.json" --settings "$S/overflow-on.json" --jobs "a b"
check_plan "status unreadable (no token) -> every job fallback" \
  "{\"a\":$G,\"b\":$G}" b "RUNNER_STATUS_TOKEN" \
  -- "${pub[@]}" --runners-error "RUNNER_STATUS_TOKEN isn't set in this repo" --jobs "a b"
check_plan "one key per matrix shard -> split by shard" \
  "{\"test-1\":$P,\"test-2\":$P,\"test-3\":$G}" test-3 "overflow mode on" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "test-1 test-2 test-3"
check_plan "extra spaces and newlines between keys are ignored" \
  "{\"a\":$P,\"b\":$P,\"c\":$G}" c "overflow mode on" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "  a
  b   c "
check_plan "no --jobs -> empty plan" "{}" none "" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json"
check "with --jobs, runner keeps its meaning (idle pool -> pool)" "$POOL" "idle" \
  -- "${pub[@]}" --runners "$R/idle.json" --settings "$S/overflow-on.json" --jobs "a b c"
for bad in "a a" "Lint lint" "a.b" "1a" "a;b"; do
  if "$decide" "${pub[@]}" --runners "$R/idle.json" --jobs "$bad" >/dev/null 2>&1; then
    fail=$((fail + 1)); echo "FAIL --jobs '$bad' is accepted"
  else pass=$((pass + 1)); echo "ok   --jobs '$bad' is refused"; fi
done

echo "# Probes: one per key the plan puts on the pool under overflow mode on (docs/adr/0003)"
# check_line NAME KEY EXPECTED_VALUE -- decide.sh arguments...
# Checks one output line exactly; a JSON value is compared as JSON.
check_line() {
  local name=$1 key=$2 want=$3; shift 4
  local out got
  out=$("$decide" "$@" 2>&1)
  got=$(sed -n "s/^$key=//p" <<<"$out")
  if [ "$got" = "$want" ] || jq -en --argjson got "${got:-null}" --argjson want "$want" '$got == $want' >/dev/null 2>&1; then
    pass=$((pass + 1)); echo "ok   $name"
  else
    fail=$((fail + 1))
    echo "FAIL $name"
    echo "     want $key=$want"
    echo "     got  $key=$got"
    sed 's/^/     | /' <<<"$out"
  fi
}
on=(--settings "$S/overflow-on.json")
check_line "overflow on, 2 idle, 3 jobs -> probes for the 2 pool keys" probes '["lint","unit"]' \
  -- "${pub[@]}" --runners "$R/idle.json" "${on[@]}" --jobs "lint unit e2e"
check_line "overflow on, 2 idle, 2 jobs -> a probe each" probes '["a","b"]' \
  -- "${priv[@]}" --runners "$R/idle.json" "${on[@]}" --jobs "a b"
check_line "overflow on, all busy -> no probes" probes '[]' \
  -- "${pub[@]}" --runners "$R/all-busy.json" "${on[@]}" --jobs "a b"
check_line "fork pull request, overflow on, idle -> no probes" probes '[]' \
  -- --visibility public --fork true --deploy false --runners "$R/idle.json" "${on[@]}" --jobs "a b"
check_line "deploy, overflow on, idle -> no probes" probes '[]' \
  -- --visibility private --fork false --deploy true --runners "$R/idle.json" "${on[@]}" --jobs "a b"
check_line "forced pool, overflow on, idle -> no probes" probes '[]' \
  -- "${pub[@]}" --runners "$R/idle.json" "${on[@]}" --force pool --jobs "a b"
check_line "forced fallback -> no probes" probes '[]' \
  -- "${pub[@]}" --runners "$R/idle.json" "${on[@]}" --force fallback --jobs "a b"
check_line "pool offline -> no probes" probes '[]' \
  -- "${pub[@]}" --runners "$R/offline.json" "${on[@]}" --jobs "a b"
check_line "status unreadable -> no probes" probes '[]' \
  -- "${pub[@]}" --runners-error "gh: HTTP 502" "${on[@]}" --jobs "a b"

off=(--settings "$S/overflow-off.json")
check_line "overflow off, idle pool -> every pool key probed" probes '["a","b","c"]' \
  -- "${pub[@]}" --runners "$R/idle.json" "${off[@]}" --jobs "a b c"
check_line "overflow off, all busy -> every pool key probed" probes '["a","b"]' \
  -- "${priv[@]}" --runners "$R/all-busy.json" "${off[@]}" --jobs "a b"
check_line "forced pool, overflow off, busy -> no probes" probes '[]' \
  -- "${pub[@]}" --runners "$R/all-busy.json" "${off[@]}" --force pool --jobs "a b"

echo "# A caller without --jobs is a one-job plan: one probe, named runner, and no plan output"
check_line "no --jobs, overflow on, idle -> one probe"   probes '["runner"]' -- "${pub[@]}" --runners "$R/idle.json" "${on[@]}"
check_line "no --jobs, overflow off, busy -> one probe"  probes '["runner"]' -- "${pub[@]}" --runners "$R/all-busy.json" "${off[@]}"
check_line "no --jobs, overflow on, busy -> no probe"    probes '[]' -- "${pub[@]}" --runners "$R/all-busy.json" "${on[@]}"
check_line "no --jobs, forced pool -> no probe"          probes '[]' -- "${pub[@]}" --runners "$R/idle.json" --force pool
check_line "no --jobs, fork pull request -> no probe"    probes '[]' -- --visibility public --fork true --deploy false --runners "$R/idle.json"
check_line "no --jobs, probed -> plan still empty"       plan '{}' -- "${pub[@]}" --runners "$R/idle.json" "${on[@]}"

echo "# Probe deadline: the repo's CI_PROBE_WAIT_MINUTES, else ci-shared's probe_wait_minutes, else 3"
idle_on=("${pub[@]}" --runners "$R/idle.json" --jobs "a b c")
check_line "settings 5 -> 5"                    probe_wait_minutes 5 -- "${idle_on[@]}" --settings "$S/probe-wait-5.json"
check_line "settings 5 -> from ci-shared"       probe_wait_from ci-shared -- "${idle_on[@]}" --settings "$S/probe-wait-5.json"
check_line "settings 5, repo 7 -> 7"            probe_wait_minutes 7 -- "${idle_on[@]}" --settings "$S/probe-wait-5.json" --repo-probe-wait 7
check_line "settings 5, repo 7 -> from repo"    probe_wait_from repo -- "${idle_on[@]}" --settings "$S/probe-wait-5.json" --repo-probe-wait 7
check_line "settings 5, repo blank -> 5"        probe_wait_minutes 5 -- "${idle_on[@]}" --settings "$S/probe-wait-5.json" --repo-probe-wait ""
check_line "no probe_wait_minutes -> default 3" probe_wait_minutes 3 -- "${idle_on[@]}" "${on[@]}"
check_line "no probe_wait_minutes -> built-in"  probe_wait_from built-in -- "${idle_on[@]}" "${on[@]}"
check_line "settings unreadable -> 3, says why" probe_wait_from "built-in; ci-shared's settings unreadable" -- "${idle_on[@]}" --settings "$S/not-json.txt"
check_line "settings 'soon' -> 3"               probe_wait_minutes 3 -- "${idle_on[@]}" --settings "$S/probe-wait-invalid.json"
check_line "settings 'soon' -> says why"        probe_wait_from "built-in; ci-shared's probe_wait_minutes 'soon' isn't a whole number of minutes from 1 to 30" \
  -- "${idle_on[@]}" --settings "$S/probe-wait-invalid.json"
check_line "settings 90 -> 3"                   probe_wait_minutes 3 -- "${idle_on[@]}" --settings "$S/probe-wait-too-long.json"
check_line "repo 'x' -> 3, says why"            probe_wait_from "built-in; the repo's CI_PROBE_WAIT_MINUTES 'x' isn't a whole number of minutes from 1 to 30" \
  -- "${idle_on[@]}" --settings "$S/probe-wait-5.json" --repo-probe-wait x
check_line "repo 0 -> 3"                        probe_wait_minutes 3 -- "${idle_on[@]}" --settings "$S/probe-wait-5.json" --repo-probe-wait 0
check_line "repo 30 -> 30"                      probe_wait_minutes 30 -- "${idle_on[@]}" --repo-probe-wait 30

echo "# Re-check: which planned pool keys keep the pool, given the probe run's job states (docs/adr/0003)"
# The decisions the re-check starts from, as the pick job hands them on.
recheck=$here/../recheck.sh
J=$here/jobs
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
"$decide" "${pub[@]}" --runners "$R/idle.json" "${on[@]}" --jobs "lint unit e2e" > "$tmp/split"        # lint, unit probed
"$decide" "${priv[@]}" --runners "$R/idle.json" --settings "$S/probe-wait-5.json" --jobs "lint unit" > "$tmp/both"  # 5 minutes
"$decide" "${pub[@]}" --runners "$R/all-busy.json" "${on[@]}" --jobs "lint unit" > "$tmp/busy"         # no probes
# check_recheck NAME DECISION KEY WANT -- recheck.sh arguments...
# Checks one output line of the re-check of DECISION: exactly, as JSON, or (WANT starting ~) containing it.
check_recheck() {
  local name=$1 decision=$2 key=$3 want=$4; shift 5
  local out got ok=false
  out=$("$recheck" --decision "$decision" --probe-id ab12 "$@" 2>&1)
  got=$(sed -n "s/^$key=//p" <<<"$out")
  if [[ "$want" == '~'* ]]; then [[ "$got" == *"${want#\~}"* ]] && ok=true
  elif [ "$got" = "$want" ]; then ok=true
  elif jq -en --argjson got "${got:-null}" --argjson want "$want" '$got == $want' >/dev/null 2>&1; then ok=true; fi
  if $ok; then pass=$((pass + 1)); echo "ok   $name"
  else
    fail=$((fail + 1))
    echo "FAIL $name"
    echo "     want $key=$want"
    echo "     got  $key=$got"
    sed 's/^/     | /' <<<"$out"
  fi
}
check_recheck "all probes start -> the plan stands" "$tmp/split" plan "{\"lint\":$P,\"unit\":$P,\"e2e\":$G}" -- --states "$J/all-started.json"
check_recheck "all probes start -> settled"         "$tmp/split" settled true -- --states "$J/all-started.json"
check_recheck "all probes start -> says so"         "$tmp/split" recheck "~2 of 2 probes started, so the plan stands" -- --states "$J/all-started.json"
check_recheck "all probes start -> runner stays pool" "$tmp/split" runner "$P" -- --states "$J/all-started.json"
check_recheck "one of two starts -> lint (first in caller order) keeps the pool, unit moves" \
  "$tmp/split" plan "{\"lint\":$P,\"unit\":$G,\"e2e\":$G}" -- --states "$J/second-started.json"
check_recheck "one of two starts -> not settled yet"  "$tmp/split" settled false -- --states "$J/second-started.json"
out=$("$recheck" --decision "$tmp/split" --probe-id ab12 --states "$J/second-started.json")
why=$(sed -n 's/^plan_why=//p' <<<"$out")
if [[ "$(jq -r .unit <<<"$why")" == *"only 1 of 2 probes started within 3 minutes"*"fallback is ubuntu-latest"* ]] \
   && [[ "$(jq -r .lint <<<"$why")" == *"idle pool runner"* ]]; then pass=$((pass + 1)); echo "ok   one of two starts -> each key's why"
else fail=$((fail + 1)); echo "FAIL one of two starts -> each key's why"; echo "     got $why"; fi
check_recheck "one of two starts -> says what moved"  "$tmp/split" recheck "~1 of 2 probes started within 3 minutes, so unit moved to the fallback" -- --states "$J/second-started.json"
check_recheck "one of two starts -> runner stays pool" "$tmp/split" runner "$P" -- --states "$J/second-started.json"
check_recheck "one of two starts -> reason says the re-check moved a job" "$tmp/split" reason "~the re-check moved 1 job to the fallback" -- --states "$J/second-started.json"
check_recheck "a probe that finished counts, one cancelled while queued doesn't" \
  "$tmp/split" plan "{\"lint\":$P,\"unit\":$G,\"e2e\":$G}" -- --states "$J/finished-and-cancelled.json"
check_recheck "none start -> every key to the fallback" "$tmp/both" plan "{\"lint\":$U,\"unit\":$U}" -- --states "$J/none-started.json"
check_recheck "none start -> runner is the fallback"  "$tmp/both" runner "$U" -- --states "$J/none-started.json"
check_recheck "none start -> pool false"              "$tmp/both" pool false -- --states "$J/none-started.json"
check_recheck "none start -> choice fallback"         "$tmp/both" choice fallback -- --states "$J/none-started.json"
check_recheck "none start -> reason names the deadline" "$tmp/both" reason "~none of the 2 probes started within 5 minutes" -- --states "$J/none-started.json"
check_recheck "none start -> says what moved"         "$tmp/both" recheck "~0 of 2 probes started within 5 minutes, so lint and unit moved to the fallback" -- --states "$J/none-started.json"
check_recheck "another picker call's probe doesn't count" "$tmp/both" plan "{\"lint\":$U,\"unit\":$U}" -- --states "$J/only-another-call-started.json"
# A found run with no jobs failed at startup: that says nothing about the pool's room. A run not listed
# yet reads the same, and the workflow keeps polling until the deadline.
none=(--states "$J/no-jobs.json")
check_recheck "probe run has no jobs -> the plan stands"  "$tmp/both" plan "{\"lint\":$P,\"unit\":$P}" -- "${none[@]}"
check_recheck "probe run has no jobs -> runner stays pool" "$tmp/both" runner "$P" -- "${none[@]}"
check_recheck "probe run has no jobs -> warns"            "$tmp/both" warning \
  "~the probe run has no jobs (it may have failed at startup), so the plan stands as picked" -- "${none[@]}"
check_recheck "probe run has no jobs -> not settled"      "$tmp/both" settled false -- "${none[@]}"
check_recheck "states unreadable (gh failed) -> the plan stands" "$tmp/split" plan "{\"lint\":$P,\"unit\":$P,\"e2e\":$G}" -- --states-error "gh: HTTP 403"
check_recheck "states unreadable (gh failed) -> settled" "$tmp/split" settled true -- --states-error "gh: HTTP 403"
check_recheck "states unreadable (gh failed) -> warns" "$tmp/split" warning "~couldn't read the probe run's job states (gh: HTTP 403)" -- --states-error "gh: HTTP 403"
check_recheck "states unreadable (403 body) -> the plan stands" "$tmp/both" plan "{\"lint\":$P,\"unit\":$P}" -- --states "$J/forbidden.json"
check_recheck "states unreadable (403 body) -> warns with the message" "$tmp/both" warning "~Resource not accessible by personal access token" -- --states "$J/forbidden.json"
check_recheck "states unreadable (not JSON) -> warns" "$tmp/both" warning "~couldn't read the probe run's job states" -- --states "$R/not-json.txt"
check_recheck "probe token missing -> the plan stands" "$tmp/split" plan "{\"lint\":$P,\"unit\":$P,\"e2e\":$G}" -- --probe-run-error "CI_SHARED_PROBE_TOKEN isn't set in this repo"
check_recheck "probe token missing -> settled"      "$tmp/split" settled true -- --probe-run-error "CI_SHARED_PROBE_TOKEN isn't set in this repo"
check_recheck "probe token missing -> warns"        "$tmp/split" warning "~couldn't start the probe run (CI_SHARED_PROBE_TOKEN isn't set in this repo), so the plan stands as picked" -- --probe-run-error "CI_SHARED_PROBE_TOKEN isn't set in this repo"
check_recheck "probe run failed to start -> the plan stands" "$tmp/both" plan "{\"lint\":$P,\"unit\":$P}" -- --probe-run-error "HTTP 403: Resource not accessible by personal access token"
check_recheck "probe run failed to start -> runner stays pool" "$tmp/both" runner "$P" -- --probe-run-error "HTTP 403"
check_recheck "probe run failed to start -> warns with the error" "$tmp/both" warning "~couldn't start the probe run (HTTP 403" -- --probe-run-error "HTTP 403"
check_recheck "states readable -> no warning"        "$tmp/split" warning "" -- --states "$J/all-started.json"
check_recheck "no probes -> the plan stands"          "$tmp/busy" plan "{\"lint\":$G,\"unit\":$G}" --
check_recheck "no probes -> settled"                  "$tmp/busy" settled true --
check_recheck "no probes -> nothing to say"           "$tmp/busy" recheck "" --
check_recheck "no probes -> reason unchanged"         "$tmp/busy" reason "~all 6 pool runners busy and overflow mode on" --
check_recheck "outputs keep fallback"                 "$tmp/both" fallback "$U" -- --states "$J/none-started.json"
if "$recheck" --decision "$tmp/split" --probe-id ab12 >/dev/null 2>&1; then
  fail=$((fail + 1)); echo "FAIL probes without --states or --states-error is accepted"
else pass=$((pass + 1)); echo "ok   probes without --states or --states-error is refused"; fi

echo "# Re-check with overflow mode off: a late probe moves its key only if the pool has gone offline"
"$decide" "${pub[@]}" --runners "$R/all-busy.json" "${off[@]}" --jobs "lint unit" > "$tmp/wait"
late=(--states "$J/none-started.json")
busy=("${late[@]}" --runners "$R/all-busy.json")
gone=("${late[@]}" --runners "$R/offline.json")
check_recheck "off, late, pool busy -> keeps the pool"   "$tmp/wait" plan "{\"lint\":$P,\"unit\":$P}" -- "${busy[@]}"
check_recheck "off, late, pool busy -> runner stays pool" "$tmp/wait" runner "$P" -- "${busy[@]}"
check_recheck "off, late, pool busy -> settled"          "$tmp/wait" settled true -- "${busy[@]}"
check_recheck "off, late, pool busy -> says so"          "$tmp/wait" recheck \
  "~0 of 2 probes started within 3 minutes, but the pool is online, so lint and unit stay on the pool" -- "${busy[@]}"
check_recheck "off, one late, pool busy -> keeps the pool" "$tmp/wait" plan "{\"lint\":$P,\"unit\":$P}" \
  -- --states "$J/second-started.json" --runners "$R/busy-and-offline.json"
check_recheck "off, late, pool offline -> fallback"      "$tmp/wait" plan "{\"lint\":$G,\"unit\":$G}" -- "${gone[@]}"
check_recheck "off, late, pool offline -> runner is the fallback" "$tmp/wait" runner "$G" -- "${gone[@]}"
check_recheck "off, late, pool offline -> says why"      "$tmp/wait" plan_why "~the pool is offline" -- "${gone[@]}"
check_recheck "off, late, pool offline -> reason says why" "$tmp/wait" reason "~the pool is offline" -- "${gone[@]}"
check_recheck "off, late, no runner list yet -> plan stands" "$tmp/wait" plan "{\"lint\":$P,\"unit\":$P}" -- "${late[@]}"
check_recheck "off, late, no runner list yet -> not settled" "$tmp/wait" settled false -- "${late[@]}"
check_recheck "off, late, runner list failed -> plan stands" "$tmp/wait" plan "{\"lint\":$P,\"unit\":$P}" \
  -- "${late[@]}" --runners-error "gh: HTTP 502"
check_recheck "off, late, runner list failed -> warns"   "$tmp/wait" warning \
  "~couldn't read a fresh runner list (gh: HTTP 502), so the plan stands as picked" -- "${late[@]}" --runners-error "gh: HTTP 502"
check_recheck "off, late, runner list is an error body -> warns" "$tmp/wait" warning "~Bad credentials" \
  -- "${late[@]}" --runners "$R/bad-credentials.json"
check_recheck "on, late, pool busy -> still moves"       "$tmp/both" plan "{\"lint\":$U,\"unit\":$U}" -- "${busy[@]}"

echo "# Re-check of a caller without --jobs: runner, pool and reason come from the re-check"
"$decide" "${pub[@]}" --runners "$R/idle.json" "${on[@]}" > "$tmp/one"
"$decide" "${priv[@]}" --runners "$R/all-busy.json" "${off[@]}" > "$tmp/one-wait"
started=(--states "$J/one-job-started.json")
queued=(--states "$J/one-job-queued.json")
check_recheck "one job, probe starts -> runner stays pool" "$tmp/one" runner "$P" -- "${started[@]}"
check_recheck "one job, probe starts -> pool true"         "$tmp/one" pool true -- "${started[@]}"
check_recheck "one job, probe starts -> pick's reason"     "$tmp/one" reason "2 of 6 pool runners idle" -- "${started[@]}"
check_recheck "one job, on, late -> runner is the fallback" "$tmp/one" runner "$G" -- "${queued[@]}"
check_recheck "one job, on, late -> pool false"            "$tmp/one" pool false -- "${queued[@]}"
check_recheck "one job, on, late -> reason" "$tmp/one" reason \
  "2 of 6 pool runners idle at the pick, but its probe didn't start within 3 minutes; fallback is ubuntu-latest (public repo)" -- "${queued[@]}"
check_recheck "one job, on, late -> says what moved" "$tmp/one" recheck \
  "0 of 1 probe started within 3 minutes, so runner moved to the fallback" -- "${queued[@]}"
check_recheck "one job, on, late -> plan still empty"      "$tmp/one" plan '{}' -- "${queued[@]}"
check_recheck "one job, off, late, pool busy -> keeps the pool" "$tmp/one-wait" runner "$P" -- "${queued[@]}" --runners "$R/all-busy.json"
check_recheck "one job, off, late, pool offline -> fallback"    "$tmp/one-wait" runner "$U" -- "${queued[@]}" --runners "$R/offline.json"
check_recheck "one job, off, late, pool offline -> reason"      "$tmp/one-wait" reason "~its probe didn't start within 3 minutes and the pool is offline" \
  -- "${queued[@]}" --runners "$R/offline.json"

echo "# Outputs"
out=$("$decide" "${priv[@]}" --runners "$R/all-busy.json" --repo-size ubicloud-standard-4)
for want in 'choice=pool' 'pool=true' 'fallback="ubicloud-standard-4"' 'overflow=off' 'fallback_size=ubicloud-standard-4 (repo)'; do
  if grep -qxF "$want" <<<"$out"; then pass=$((pass + 1)); echo "ok   output $want"
  else fail=$((fail + 1)); echo "FAIL output $want missing"; sed 's/^/     | /' <<<"$out"; fi
done
out=$("$decide" "${pub[@]}" --runners "$R/offline.json")
for want in 'choice=fallback' 'pool=false' 'fallback="ubuntu-latest"'; do
  if grep -qxF "$want" <<<"$out"; then pass=$((pass + 1)); echo "ok   output $want"
  else fail=$((fail + 1)); echo "FAIL output $want missing"; sed 's/^/     | /' <<<"$out"; fi
done
if "$decide" --visibility public --fork false --deploy false --runners "$R/idle.json" --force sideways >/dev/null 2>&1; then
  fail=$((fail + 1)); echo "FAIL unknown --force value is accepted"
else pass=$((pass + 1)); echo "ok   unknown --force value is refused"; fi

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
