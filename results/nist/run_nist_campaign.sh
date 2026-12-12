#!/bin/sh
# run_nist_campaign.sh - ten-key NIST SP 800-22 campaign (3 modes x 10 keys)
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 12/12/2026
# SPDX-License-Identifier: MIT
#
# Recreated for release v1.1. For each (mode, key) it
#   1. writes 1,562,500 blocks (100 x 1 Mbit) with c/nist_stream_gen to
#      <stream_dir>/<mode>_key<N>.bin,
#   2. runs `assess` through run_assess.exp,
#   3. copies finalAnalysisReport.txt and the console transcript to
#      <out_dir>/<mode>/key<N>/, replacing <stream_dir> by the placeholder
#      "<stream_dir>" as in the deposited files.
# The 30 combinations run one after another (assess uses fixed output paths
# inside <sts_dir>, so two copies must not share one <sts_dir>).
#
# Usage (from the repository root, after building c/nist_stream_gen):
#   sh results/nist/run_nist_campaign.sh <sts_dir> <stream_dir> <out_dir> [<mode>:<key> ...]
# With no <mode>:<key> arguments, all 30 combinations are run, e.g.
#   sh results/nist/run_nist_campaign.sh ~/sts-2.1.2 /tmp/streams /tmp/nist_out parc:0
# re-runs only PARC key0. Point <out_dir> away from results/nist to keep
# the deposited files untouched.

set -eu
if [ $# -lt 3 ]; then
    echo "usage: $0 <sts_dir> <stream_dir> <out_dir> [<mode>:<key> ...]" >&2
    exit 2
fi
STS=$1; STREAMS=$2; OUT=$3; shift 3
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
GEN="$REPO/c/nist_stream_gen"
[ -x "$GEN" ] || { echo "build c/nist_stream_gen first (see README)" >&2; exit 1; }
mkdir -p "$STREAMS" "$OUT"
STREAMS=$(cd "$STREAMS" && pwd)

# key table: results/nist/README.md (Python random.seed(20260914))
key_row() {
    case $1 in
        0) echo "bcd7fb5e6967d9e8 77fb2c0a9f29f78f 583e4eeaaac45350 becccfc892529f2f" ;;
        1) echo "0063bb62d4ca91d7 59973a93bdfec7ce bd414344bf0cdf4a 49b0761aa1aa2a9b" ;;
        2) echo "d9cf9029d17dfb4c aecf293c87c571ec 8b9f45a630e909c7 48e0171fa6de3477" ;;
        3) echo "5d4dece30fbbe809 c8e083e6b8d71a75 56d3ae9629bac30f 1b09a7dc39e35af8" ;;
        4) echo "c50c6445c946aff6 806625391869c2e2 da7bfc6d58c668e5 42e7bf9cd7707025" ;;
        5) echo "e413849678f15ba4 097d925671e0bf7d de9e1df276a3eb29 b9c58a3fc8aa6956" ;;
        6) echo "339e239f170a9bb4 e0aeb37581d27b8e 3e4b315b52c8c893 6629108a8b9d65af" ;;
        7) echo "2fa74abce7cf72bb ef0cc43adfba2d34 200d5a339c65bf07 0f56bd3d49f80960" ;;
        8) echo "fce05dbc60f931b4 ae2e9f10e0ec9480 7a9ddd80204697d3 77b91bb4bb121af5" ;;
        9) echo "cdae568cde7bd671 19cf09e58b538b6f 7c254a411930c2ef e9a526a0568e84ac" ;;
        *) echo "unknown key $1" >&2; exit 2 ;;
    esac
}

if [ $# -eq 0 ]; then
    set --
    for m in parc ctr ofb; do for k in 0 1 2 3 4 5 6 7 8 9; do set -- "$@" "$m:$k"; done; done
fi

for job in "$@"; do
    mode=${job%%:*}; key=${job#*:}
    row=$(key_row "$key")
    read -r k0 k1 c0 f0 <<EOF
$row
EOF
    stream="$STREAMS/${mode}_key${key}.bin"
    dest="$OUT/$mode/key$key"
    mkdir -p "$dest"
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $mode key$key: generating stream"
    "$GEN" "$mode" "$k0" "$k1" "$c0" "$f0" 1562500 "$stream"
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $mode key$key: assess"
    expect "$HERE/run_assess.exp" "$STS" "$stream" > "$dest/assess_console.log"
    for f in "$STS/experiments/AlgorithmTesting/finalAnalysisReport.txt" "$dest/assess_console.log"; do
        sed "s|$STREAMS|<stream_dir>|g" "$f" > "$dest/.tmp" && mv "$dest/.tmp" "$dest/$(basename "$f")"
    done
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] $mode key$key: done"
done
