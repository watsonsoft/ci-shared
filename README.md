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

A key is a job key as GitHub writes one (a letter or `_`, then letters, digits, `-` or `_`), named once; the picker fails on any other. With overflow mode on and some pool runners idle, the first k keys go to the pool, k being the number of idle pool runners, and the rest go to the fallback. In every other case each key goes where `runner` points: all to the pool when overflow mode is off (busy runners are waited for) or the caller forces the pool, and all to the fallback for a fork pull request, a deploy, `force: fallback`, or a pool that is offline or whose status is unreadable. The job summary lists each key's runner and why. Without `jobs`, `plan` is `{}`. A matrix job takes one key per shard, so shards can split between the pool and the fallback.

**The status token** `RUNNER_STATUS_TOKEN` is a fine-grained token for the `watsonsoft` organization with two permissions:

- organization "Self-hosted runners: read", to list the pool's runners;
- repository "Actions: read" on all repositories, so the re-check of per-job routing ([ADR 0003](docs/adr/0003-per-job-routing-confirmed-by-probes.md)) can read the run's job states and see which probes have started. A reusable workflow can't grant itself this permission. Every caller grants only `contents: read`, so the token carries it.

**The rule** ([`picker/decide.sh`](picker/decide.sh)):

1. A pull request from a fork, or a deploy, goes to the fallback.
2. Otherwise, if any pool runner (label `home-wsl`) is online, the pool. If every pool runner is busy the job waits for one, unless overflow mode is on: then the fallback.
3. With the pool offline, or its status unreadable (no token, an API error), the fallback.

The fallback is `ubuntu-latest` for a public repo and Ubicloud for a private one. The picker's own job runs on `ubuntu-latest` or `ubicloud-standard-2`, never the pool.

**The Ubicloud size** is set centrally like overflow mode: `fallback_size` in [`settings.json`](settings.json) on `main`, which the owner sets with `ci-fallback-size <label>`. A repo variable `CI_FALLBACK_SIZE` overrides it for one repo (`ci-fallback-size <label> --repo NAME`). With neither, it's `ubicloud-standard-2`. A value that isn't a Ubicloud label gives `ubicloud-standard-2`, and the job summary says why. Jobs that must stay off the pool (deploys, Supabase jobs) use the `fallback` output, so they follow the size too. The `fallback-size` input was retired in v1.1.0: it's still accepted, ignored, and flagged in the summary.

**Versions:** `v1` moves to each backward-compatible release (`v1.0.0`, `v1.1.0`, ...) once its tests and the sample caller are green on `main`. A breaking change is `v2`.

**Overflow mode** is [`settings.json`](settings.json) on `main`, read at every run whatever tag a repo pins. The owner flips it with `ci-overflow on|off`. A repo variable `CI_OVERFLOW` (`on`/`off`) overrides it for one repo. Unreadable counts as off.

**Tests**: `picker/tests/test-decide.sh` runs the decision against saved runner-list responses in `picker/tests/responses/`. [`sample-caller.yml`](.github/workflows/sample-caller.yml) runs the picker for real on every push and pull request.
