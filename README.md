# ci-shared

Shared CI for watsonsoft: the runner picker and the runner pool's self-test.

## Runner picker

One reusable workflow, [`runner-picker.yml`](.github/workflows/runner-picker.yml), chooses where every repo's CI jobs run. Pin it by tag:

```yaml
jobs:
  pick:
    uses: watsonsoft/ci-shared/.github/workflows/runner-picker.yml@v1   # moves to each v1.x.y; pin v1.1.0 to stay put
    secrets: inherit            # RUNNER_STATUS_TOKEN, set in each repo by the owner's token script
    # with:
    #   deploy: true                         # a deploy-only workflow: always the fallback
    #   force: fallback                      # pool | fallback, to validate one path

  test:
    needs: pick
    runs-on: ${{ fromJSON(needs.pick.outputs.runner) }}

  deploy:                       # deploy jobs never run on the pool
    needs: pick
    runs-on: ${{ fromJSON(needs.pick.outputs.fallback) }}
```

Outputs: `runner` and `fallback` (JSON for `fromJSON`), `pool` (`'true'` when the jobs go to the pool), `reason` and `plan` (below). The picker writes its choice and the reason to its job summary.

**The routing plan.** A caller with several jobs names them in the `jobs` input, space-separated, most important first, and each job reads its runner from the `plan` output, a JSON object with one key per name:

```yaml
jobs:
  pick:
    uses: watsonsoft/ci-shared/.github/workflows/runner-picker.yml@v1
    secrets: inherit
    with:
      jobs: lint test-1 test-2 e2e

  lint:
    needs: pick
    runs-on: ${{ fromJSON(needs.pick.outputs.plan).lint }}

  test:                         # one plan key per matrix shard
    needs: pick
    strategy:
      matrix:
        shard: [1, 2]
    runs-on: ${{ fromJSON(needs.pick.outputs.plan)[format('test-{0}', matrix.shard)] }}

  e2e:
    needs: pick
    runs-on: ${{ fromJSON(needs.pick.outputs.plan).e2e }}
```

A key is a job key as GitHub writes one: a letter or `_`, then letters, digits, `-` or `_`. Each key may appear once, ignoring case, and the picker fails on any other list. With overflow mode on and some pool runners idle, the first k keys go to the pool, k being the number of idle pool runners, and the rest go to the fallback, so a matrix job's shards can split between the two. In every other case each key goes where `runner` points. That is the pool when overflow mode is off (busy runners are waited for) or the caller forces the pool. It is the fallback for a fork pull request, a deploy, `force: fallback`, or a pool that is offline or whose status is unreadable. The job summary lists each key's runner and why. Without `jobs`, `plan` is `{}`, and the caller counts as a one-job plan: the pick queues one probe for it, and `runner`, `pool` and `reason` come from the re-check.

**The status token** `RUNNER_STATUS_TOKEN` is a fine-grained token for the `watsonsoft` organization with two permissions:

- organization "Self-hosted runners: read", to list the pool's runners;
- repository "Actions: read" on all repositories, so the re-check of per-job routing ([ADR 0003](docs/adr/0003-per-job-routing-confirmed-by-probes.md)) can read the probe run's job states and see which probes have started. A reusable workflow can't grant itself this permission. Every caller grants only `contents: read`, so the token carries it.

**The probe token** `CI_SHARED_PROBE_TOKEN` is a fine-grained token limited to `watsonsoft/ci-shared`, with repository "Actions: read and write". When a plan puts keys on the pool (or a caller without `jobs` gets the pool) and the caller didn't force it, the pick uses it to start a run of [`probe.yml`](.github/workflows/probe.yml) with one probe per pool key, and the re-check uses it to cancel that run once it has decided. The probes run in ci-shared, not the caller's run, so a probe that never starts can't hold the caller's jobs. Set it in each caller repo; `secrets: inherit` passes it, and a caller that lists its secrets adds `CI_SHARED_PROBE_TOKEN: ${{ secrets.CI_SHARED_PROBE_TOKEN }}`. Without it the re-check keeps the plan as picked and the job summary warns. The same happens when the probe run has no jobs at the deadline, which means it failed at startup.

**The rule** ([`picker/decide.sh`](picker/decide.sh)):

1. A pull request from a fork, or a deploy, goes to the fallback.
2. Otherwise, if any pool runner (label `home-wsl`) is online, the pool. If every pool runner is busy the job waits for one, unless overflow mode is on: then the fallback.
3. With the pool offline, or its status unreadable (no token, an API error), the fallback.

The fallback is `ubuntu-latest` for a public repo and Ubicloud for a private one. The picker's own jobs, the pick and the re-check, run on `ubuntu-latest` for every caller, never the pool. For a private repo they use a few seconds of GitHub's included minutes, and they start without waiting for a Ubicloud machine while the probes hold pool runners (#32).

**The Ubicloud size** is set centrally like overflow mode: `fallback_size` in [`settings.json`](settings.json) on `main`, which the owner sets with `ci-fallback-size <label>`. A repo variable `CI_FALLBACK_SIZE` overrides it for one repo (`ci-fallback-size <label> --repo NAME`). With neither, it's `ubicloud-standard-2`. A value that isn't a Ubicloud label gives `ubicloud-standard-2`, and the job summary says why. Jobs that must stay off the pool (deploys, Supabase jobs) use the `fallback` output, so they follow the size too. The `fallback-size` input was retired in v1.1.0: it's still accepted, ignored, and flagged in the summary.

**Versions:** `v1` moves to each backward-compatible release (`v1.0.0`, `v1.1.0`, ...) once its tests and the sample caller are green on `main`. A breaking change is `v2`.

**Overflow mode** is [`settings.json`](settings.json) on `main`, read at every run whatever tag a repo pins. The owner flips it with `ci-overflow on|off`. A repo variable `CI_OVERFLOW` (`on`/`off`) overrides it for one repo. Unreadable counts as off.

**The probe deadline** is how long the re-check waits for probes to start: `probe_wait_minutes` in [`settings.json`](settings.json) on `main`, overridden for one repo by its variable `CI_PROBE_WAIT_MINUTES`, else 3. A value that isn't a whole number of minutes from 1 to 30 gives 3, and the job summary says why. Under overflow mode, a key whose probe hasn't started by then moves to the fallback, latest keys first; a caller without `jobs` has its `runner` moved. With overflow mode off, it moves only if a fresh runner list shows the pool offline; a busy pool is waited for. The summary says what moved and why. `force: pool` queues no probes.

**Tests**: `picker/tests/test-decide.sh` runs the decision against saved runner-list responses in `picker/tests/responses/`, and the re-check against saved probe-run job lists in `picker/tests/jobs/`. [`sample-caller.yml`](.github/workflows/sample-caller.yml) runs the picker for real on every push and pull request.
