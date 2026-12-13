# Per-job routing, confirmed by probes on the pool

The runner picker used to answer once per run, so a whole suite went to the runner pool or to its fallback runner. It now returns a routing plan: the caller names its jobs in order, and under overflow mode the first jobs get the idle pool runners and the rest go to the fallback. Splitting serves speed: a job that would wait for a busy pool runs in the cloud instead.

A pick is a snapshot, and a job's `runs-on` can't change once it is queued. So the picker probes before it answers. For each job the plan puts on the pool, a probe job queues there, and a re-check job in the cloud waits up to a deadline for the probes to start. Each probe holds its runner until the re-check ends, so N started probes prove N runners free at once, not one runner reused N times. A job whose probe hasn't started by the deadline (`probe_wait_minutes` in `settings.json`, 3 by default) goes to its fallback. The real jobs depend on the re-check, so they queue seconds after the probes let go.

Every caller gets the re-check, including those that read only the `runner` output: the picker treats that as a one-job plan. It ships on `v1` (ADR 0002), because inputs and outputs keep their meaning, and it guards every repo against a pool that drops off after the pick. This is the pattern the `Workflow` repo ran on its own (its issue #399), moved into the picker. The picker's own decision still never runs on the pool: only probes do, and only in runs the picker already trusts with the pool (never a fork pull request or a deploy).

When only some probes start, the jobs earliest in the caller's order keep the pool: a started probe proves a free runner, and any runner can take any job. With overflow mode off, a late probe moves its job only if the pool has gone offline; a busy pool is waited for, as overflow off means. A caller that forces the pool gets no probes.

A bottleneck the re-check finds changes only the run it is in. The central overflow setting is left alone.

## Considered options

- **Re-read the runner list after a delay instead of probing.** No jobs on the pool, but an idle count can't say whether this run's jobs or another repo's get those runners.
- **Numbered slots instead of named jobs.** The picker wouldn't know which job a slot feeds, so the re-check couldn't watch it and the summary couldn't name it.
- **Flip overflow mode on centrally when the re-check finds a bottleneck.** Every repo's CI, public ones included, would need a token that writes to ci-shared's `main`, and any run could change routing for every repo.
- **Probes that start and exit at once**, as `Workflow`'s did. One free runner could pass every probe in turn, so the re-check would prove the pool alive but not how much room it has.
- **The re-check only for callers that name their jobs.** Existing callers would keep the hours-long wait when the PC drops off after a pick, to save a few seconds of probing.

## Consequences

A run that goes to the pool waits for its probes to start before its jobs queue, and pays for a short re-check job in the cloud. Between a probe ending and its real job queuing, another repo's job can still take the runner; the re-check narrows that window without closing it.
