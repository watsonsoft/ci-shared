# Coding standards

Product level: how code is written in this repo, changed by PR. Read by workers and verifiers at the point of use.

## Always ask

Things that must always come back to the Artisan. Only the Artisan changes this list (setup or a retro lesson).
- A change to the runner picker's inputs or outputs
- A new secret or token permission

## Waivers

- `type check`: Bash has no type checker; ShellCheck covers what it can.
- `coverage`: no coverage tool for Bash worth gating on (kcov is slow and flaky under set -e).
- `dependency audit`: no dependencies: the repo has no lockfile or manifest.
- `SAST`: Semgrep's Bash rules don't cover what ShellCheck misses.

## Checks

- `picker/tests/test-decide.sh`: proven to fail on 2026-12-13, breaking: flipped the expected runner in the first idle-pool case
- `scripts/lint.sh`: proven to fail on 2026-12-13, breaking: dropped -r and the quotes from a read in decide.sh

