#!/usr/bin/env bash
# Runs every scripts/test_*.tcl in its own Vivado process, a few at a time (PLAN.md 8.3).
#
#   scripts/test_all.sh [jobs]      jobs = parallel Vivado processes, default 3
#
# Vivado is taken from PATH, or from the VIVADO environment variable.
# Logs: build/test_all/<test>/output.log. Exit code 0 only if every test passed.
set -u

jobs_max=${1:-3}
vivado=${VIVADO:-vivado}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
log_root="$root/build/test_all"

if ! [[ $jobs_max =~ ^[1-9][0-9]*$ ]]; then
    echo "usage: $0 [jobs]" >&2
    exit 2
fi
if ! command -v "$vivado" > /dev/null; then
    echo "error: '$vivado' not found, add Vivado to PATH or set VIVADO" >&2
    exit 2
fi

shopt -s nullglob
scripts=("$root"/scripts/test_*.tcl)
if (( ${#scripts[@]} == 0 )); then
    echo "error: no scripts/test_*.tcl found" >&2
    exit 2
fi

# One test: runs in its own directory, so that journals and logs do not collide.
run_one() {
    local script=$1 name dir
    name=$(basename "$script" .tcl)
    dir="$log_root/$name"
    rm -rf "$dir"
    mkdir -p "$dir"
    # Passed only if Vivado succeeded and sim_common.tcl reported a pass.
    if (cd "$dir" && "$vivado" -mode batch -source "$script" > output.log 2>&1) &&
            grep -q '_tb: PASSED$' "$dir/output.log"; then
        touch "$dir/passed"
        echo "  done    $name"
    else
        echo "  failed  $name"
    fi
}

trap 'echo; echo "interrupted"; trap - INT TERM; kill 0' INT TERM

echo "Running ${#scripts[@]} tests, up to $jobs_max at a time"
for script in "${scripts[@]}"; do
    while (( $(jobs -rp | wc -l) >= jobs_max )); do
        wait -n
    done
    run_one "$script" &
done
wait

echo
echo "Summary"
failed=0
for script in "${scripts[@]}"; do
    name=$(basename "$script" .tcl)
    if [[ -e $log_root/$name/passed ]]; then
        printf '  PASS  %s\n' "$name"
    else
        printf '  FAIL  %s   (%s)\n' "$name" "${log_root#"$root"/}/$name/output.log"
        failed=$((failed + 1))
    fi
done
echo "$(( ${#scripts[@]} - failed )) passed, $failed failed"
(( failed == 0 ))
