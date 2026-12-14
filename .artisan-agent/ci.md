# CI

Kept by /artisan-agent:ci: the architecture sketch, then the CI plan. Correct a cell in the table; a rerun shows what the repo changed since.

## Architecture sketch

| Component | Path | Stack | I/O it owns | User journeys | Deploy target |
|---|---|---|---|---|---|
| Runner picker | picker | Bash, GitHub Actions | Reads the org runner list and settings.json on main |  | Callers pin it by tag; v1 moves to each v1.x.y |
| Pool self-test | self-test | Bash, GitHub Actions | Runs inside a pool job; checks the runner's boundary and memory cap |  |  |

<!-- ci-sketch scan: [] -->

## CI plan

| Component | Category | Tool | Strongest alternative, and why it lost | Needs | How it's proven | Gate or scheduled | Pick from |
|---|---|---|---|---|---|---|---|
| Runner picker | lint | ShellCheck (all findings, plus the two set -e checks) and actionlint, by `scripts/lint.sh` | bashate: style only, misses quoting bugs |  | a lint violation added to a source file | gate | none |
| Runner picker | unit tests | `picker/tests/test-decide.sh` (seam 2) | none: it is the seam spec #7 agreed on |  | an assertion in a unit test inverted | gate | none |
| Runner picker | integration tests | the Sample caller workflow, a real picker run | a local mock of GitHub: it can't run `uses:` or `runs-on` | ci | an assertion in an integration test inverted | gate | none |
| Pool self-test | lint | ShellCheck (warnings and errors) and actionlint, by `scripts/lint.sh` | bashate: style only, misses quoting bugs |  | a lint violation added to a source file | gate | none |
| Pool self-test | unit tests | none: its scripts only mean something inside a pool job | unit tests: they would mock what the self-test checks |  | an assertion in a unit test inverted | gate | none |
| Pool self-test | integration tests | the Self-test workflow, on a pool runner | none: it has to run on the pool | ci | an assertion in an integration test inverted | gate | none |
| whole repo | secrets | gitleaks CLI | GitHub secret scanning: GitHub charges for it on private repos |  | a fake access key committed | gate | starter |
| whole repo | type check |  |  |  | waived: Bash has no type checker; ShellCheck covers what it can. |  | project |
| whole repo | coverage |  |  |  | waived: no coverage tool for Bash worth gating on (kcov is slow and flaky under set -e). |  | project |
| whole repo | dependency audit |  |  |  | waived: no dependencies: the repo has no lockfile or manifest. |  | project |
| whole repo | SAST |  |  |  | waived: Semgrep's Bash rules don't cover what ShellCheck misses. |  | project |

## Recommendations

A repo with its own CI is never given a workflow. Name the ones to file as tickets (`ci.sh file`).

| # | Component | Category | Tool | Strongest alternative, and why it lost | How it's proven | Gate or scheduled | Ticket |
|---|---|---|---|---|---|---|---|
| 1 | Runner picker | unit tests | `picker/tests/test-decide.sh` (seam 2) | none: it is the seam spec #7 agreed on | an assertion in a unit test inverted | gate |  |
| 2 | Runner picker | integration tests | the Sample caller workflow, a real picker run | a local mock of GitHub: it can't run `uses:` or `runs-on` | an assertion in an integration test inverted | gate |  |
| 3 | Pool self-test | unit tests | none: its scripts only mean something inside a pool job | unit tests: they would mock what the self-test checks | an assertion in a unit test inverted | gate |  |
| 4 | Pool self-test | integration tests | the Self-test workflow, on a pool runner | none: it has to run on the pool | an assertion in an integration test inverted | gate |  |
| 5 | whole repo | secrets | gitleaks CLI | GitHub secret scanning: GitHub charges for it on private repos | a fake access key committed | gate | #15 |
