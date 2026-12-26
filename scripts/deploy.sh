#!/usr/bin/env bash
# Copies the files needed on the board into one project folder (PLAN.md 8.5).
#
#   scripts/deploy.sh [user@address]        default xilinx@192.168.3.1
#
# Layout on the board, under /home/xilinx/jupyter_notebooks/blake256:
#   *.py, demo.ipynb     driver, software model, notebook
#   *.bit, *.hwh         from deployment/, next to the notebook
#   data/                files of data/ and the .mem files of rtl/tb/data/
# ssh asks for the password once; no password is stored.
# Files of the same name on the board are overwritten; an existing demo.ipynb is first
# kept as demo.ipynb.bak, since it holds the outputs of earlier runs.
set -euo pipefail

board=${1:-xilinx@192.168.3.1}
dest=/home/xilinx/jupyter_notebooks/blake256
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

code=(
    "$root/sw/model/blake256.py"
    "$root/sw/model/timing.py"
    "$root/sw/model/profile_stages.py"
    "$root/sw/pynq/blake256_accel.py"
    "$root/sw/pynq/demo.ipynb"
)
shopt -s nullglob
bitstreams=("$root"/deployment/*.bit "$root"/deployment/*.hwh)
data=("$root"/data/* "$root"/rtl/tb/data/*.mem)

if [[ ! -e $root/deployment/blake256.bit && ! -e $root/deployment/blake256_n1.bit ]]; then
    echo "error: no bitstream in deployment/, run scripts/build.tcl first" >&2
    exit 1
fi

# One shared connection, so that the password is typed only once.
control=$(mktemp -d)
opts=(-o ControlMaster=auto -o "ControlPath=$control/%C" -o ControlPersist=60)
trap 'ssh "${opts[@]}" -O exit "$board" 2> /dev/null || true; rm -rf "$control"' EXIT

ssh "${opts[@]}" "$board" "mkdir -p '$dest/data' && cd '$dest' && { [ ! -f demo.ipynb ] || cp demo.ipynb demo.ipynb.bak; }"
scp "${opts[@]}" "${code[@]}" "${bitstreams[@]}" "$board:$dest/"
scp -r "${opts[@]}" "${data[@]}" "$board:$dest/data/"

echo "done: $board:$dest"
