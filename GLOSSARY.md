# ci-shared

Shared CI for the `watsonsoft` organization: where each repo's CI jobs run, and the checks that the runner pool is healthy. The machine side (the runner environment, CPU priority) is in the owner's pc-hardening repo.

## Routing

**Runner pool**:
The fixed set of self-hosted runners on the owner's PC, registered to the GitHub organization and shared by every repo in it.
_Avoid_: repo runners, per-repo runners, the PC runners

**Fallback runner**:
Where a CI job runs when the runner pool has no idle runner: GitHub-hosted for a public repo, Ubicloud for a private one.
_Avoid_: backup runner, cloud runner

**Runner picker**:
The shared reusable workflow that every CI repo calls to choose between the runner pool and its fallback runner.
_Avoid_: pick-runner job, check job, lookup job

**Overflow mode**:
The setting under which each job that would wait for the runner pool goes to its fallback runner instead, so one run's jobs can split between the two. When it is off, every job waits for the pool. Off by default.
_Avoid_: burst mode, fast mode

**Routing plan**:
The runner picker's answer for one run: where each of the jobs the caller named runs, the runner pool or its fallback runner.
_Avoid_: job map, slot assignment

**Probe**:
A job that does nothing but start on the runner pool and hold its runner, so the runner picker can see that the pool will take one of this run's jobs before it sends the real job there. Probes run in a probe run of ci-shared's `probe.yml`, separate from the caller's run.
_Avoid_: canary, ping job

**Re-check**:
The runner picker's second look, after its probes, that moves to the fallback runner any job whose probe hasn't started by the deadline.
_Avoid_: pick-final, confirm step
