# The runner picker's `v1` is a moving major tag

_Moved from ADR 0006 in the owner's pc-hardening repo on 2026-12-13._

ADR 0001 pins every repo to a version of the runner picker so that a change to it can't break every repo at once. `v1` was a fixed tag. pc-hardening ticket 25 sets the Ubicloud fallback size centrally, which only works if the nine repos pinned at `v1` run the new code. So `v1` now moves: a backward-compatible release gets its own tag (`v1.1.0`, `v1.2.0`, ...), and `v1` moves to it once the decision tests and the sample caller are green on main. A change that would break a caller (an input it passes failing, a different output) is `v2`, and repos move to it one at a time.

A repo that wants to stay put pins an exact tag (`@v1.0.0`) or a commit SHA.

## Considered options

- **Freeze `v1` and bump every repo to `v2`.** Each repo changes only when its own PR merges, but every central setting would need nine PRs to reach the repos, which defeats a central setting.
