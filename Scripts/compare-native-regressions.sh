#!/bin/bash
# Compare the two affected test suites against the exact pre-integration source.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
base=e40cfebb0cb4f6a86c1ed110e1aced4c179c898b
stage="$(mktemp -d "${TMPDIR:-/tmp}/diffcode-baseline.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
git -C "$root" cat-file -e "$base^{commit}"
git clone --quiet --local --no-checkout "$root" "$stage/baseline"
git -C "$stage/baseline" checkout --quiet --detach "$base"
filter='PTYTests|ShellPathTests'
echo "BASELINE $(git -C "$stage/baseline" rev-parse HEAD)"
set +e
swift test --package-path "$stage/baseline" --scratch-path "$stage/baseline-build" --jobs 4 --filter "$filter"
baseline=$?
echo "CANDIDATE $(git -C "$root" rev-parse HEAD)"
swift test --package-path "$root" --scratch-path "$root/.build-native" --jobs 4 --filter "$filter"
candidate=$?
set -e
echo "RESULT baseline=$baseline candidate=$candidate (0 = test command succeeded)"
# Even matching failure statuses do not establish matching test failures.
if [ "$baseline" -ne 0 ] || [ "$candidate" -ne 0 ]; then exit 1; fi
