#!/usr/bin/env bash
# Lint for ci-shared (CODING_STANDARDS.md, Checks).
#   picker/*.sh: every ShellCheck finding, plus the two optional checks in .shellcheckrc that catch failures
#                hidden from set -e. The decision scripts route every repo's jobs; a hidden failure routes wrongly.
#   picker/tests/, self-test/: warnings and errors only. Their notes are deliberate idioms (ok && ... || bad).
#   .github/workflows: actionlint, which also runs ShellCheck on each run: block.
# Needs shellcheck and actionlint on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
shellcheck picker/*.sh || status=1
shellcheck --severity=warning picker/tests/*.sh self-test/*.sh || status=1
actionlint || status=1
exit "$status"
