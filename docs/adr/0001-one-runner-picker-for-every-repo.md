# One runner picker for every repo, with the status token copied into each repo

_Moved from ADR 0004 in the owner's pc-hardening repo on 2026-12-13._

Each CI repo used to carry its own copy of the job that chooses a runner, and the copies had drifted (three job names, two fallback sizes). Every repo in the `watsonsoft` organization now calls one reusable workflow, the runner picker, kept in the public repo `watsonsoft/ci-shared` and pinned by version tag. When the pool is online it sends the job to the pool, and the job waits for a runner if all are busy; only when the pool is offline does the job go to its fallback runner (GitHub-hosted for a public repo, Ubicloud for a private one; the caller may pass a size). Overflow mode, a setting, changes "all busy" to mean the fallback, for when CI is overloaded and speed matters more than cost.

The picker reads the pool's status with one fine-grained token, which has two permissions: organization "Self-hosted runners: read" and repository "Actions: read" on all repositories. The first lists the pool's runners. The second lets the re-check of per-job routing (ADR 0003) read the probe run's job states, to see which probes have started. A reusable workflow can't grant itself that permission. Every caller grants only `contents: read`, so the token carries it. On GitHub Free, organization secrets don't reach private repos, so the token is stored as `RUNNER_STATUS_TOKEN` in each CI repo by a script that sets them all at once.

The probes themselves run in ci-shared (ADR 0003), and the picker starts and cancels that run with a second fine-grained token, `CI_SHARED_PROBE_TOKEN`, limited to `watsonsoft/ci-shared` with repository "Actions: read and write". It is stored in each CI repo the same way. Keeping it separate leaves `RUNNER_STATUS_TOKEN` read-only and keeps write access off every repo but ci-shared. Without it the picker still answers, with the plan as picked and a warning.

## Considered options

- **A status endpoint on the PC through the Cloudflare tunnel.** No secret, but an always-on service whose failure would silently send every job to its fallback.
- **No check, fall back on a queue timeout.** Fallbacks would wait about 10 minutes.

## Fork pull requests

The runner picker never chooses the pool for a pull request from a fork, and the organization requires approval for every external contributor's workflow runs. Two checks, so a workflow that skips the picker still can't run a stranger's code on the PC.

## Deploy jobs

Deploy jobs always run on their fallback runner, never the pool. They hold production keys, and on persistent runners shared with public repos a later job could find what they leave behind. They are rare and short, so the cost is small.
