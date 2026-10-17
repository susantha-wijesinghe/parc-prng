#!/bin/sh
# collision_run.sh - run supervisor for one collision-test run
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT
#
# Usage (also the resume command -- re-running the same invocation after
# a crash or power cut continues from the last checkpoint, since
# collision_gen's "run"/"runidx" subcommands are resume-aware):
#
#   scripts/collision_run.sh <mode> <k0hex> <k1hex> <c0hex> <f0hex> <n_blocks> <label> [idx]
#
# e.g.:
#   scripts/collision_run.sh parc bcd7fb5e6967d9e8 77fb2c0a9f29f78f 583e4eeaaac45350 becccfc892529f2f 17179869184 parc_key0
#   scripts/collision_run.sh parc 0063bb62d4ca91d7 59973a93bdfec7ce bd414344bf0cdf4a 49b0761aa1aa2a9b 17179869184 parc_key1 idx
#
# The optional trailing "idx" selects collision_gen's index-tracking mode
# (runidx/finalizeidx: every output is tagged with its source counter, so
# finalize can report exact colliding pairs, not just a count). Plain mode
# (no "idx") is unchanged otherwise.
#
# On macOS the run is wrapped in `caffeinate -dims` (prevents sleep) when
# available. If collision_gen exits non-zero (crash, OOM-kill, etc.), this
# supervisor restarts it, which resumes from the last on-disk checkpoint.
#
# Bucket files are never deleted here; run `scripts/collision_gen cleanup
# <rundir>` by hand once the results are saved. This script writes the
# finalize result (plain mode: appends to results.csv; idx mode: writes the
# per-pair CSV to results/collision/<label>_pairs.csv).
#
# Environment (defaults in brackets):
#   PARC_REPO     repository root            [parent of this script's dir]
#   COLLISION_SCRATCH  scratch root (bucket files, checkpoints, run logs);
#                 each run uses $COLLISION_SCRATCH/<label>/   [$HOME/collision_scratch]
#   COLLISION_THREADS  worker threads             [6]
#
# Build the generator first:
#   gcc -O2 -pthread -o scripts/collision_gen scripts/collision_gen.c c/prince.c

set -u
MODE="$1"; K0="$2"; K1="$3"; C0="$4"; F0="$5"; N="$6"; LABEL="$7"
IDX="${8:-}"

REPO="${PARC_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
SCRATCH="${COLLISION_SCRATCH:-$HOME/collision_scratch}/$LABEL"
GEN="$REPO/scripts/collision_gen"
THREADS="${COLLISION_THREADS:-6}"
WRAP=""
command -v caffeinate >/dev/null 2>&1 && WRAP="caffeinate -dims"
CSV="$REPO/results/collision/results.csv"
PAIRS_CSV="$REPO/results/collision/${LABEL}_pairs.csv"

mkdir -p "$SCRATCH"
mkdir -p "$REPO/results/collision"

cd "$REPO" || exit 1

RUN_CMD="run"
[ "$IDX" = "idx" ] && RUN_CMD="runidx"

ATTEMPT=0
while :; do
  ATTEMPT=$((ATTEMPT+1))
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] collision_run.sh: attempt $ATTEMPT for $LABEL ($RUN_CMD)" >> "$SCRATCH/supervisor.log"
  $WRAP "$GEN" "$RUN_CMD" "$MODE" "$K0" "$K1" "$C0" "$F0" "$N" "$SCRATCH" "$THREADS" >> "$SCRATCH/run.log" 2>&1
  RC=$?
  if [ $RC -eq 0 ]; then
    break
  fi
  if [ $RC -eq 3 ]; then
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] collision_run.sh: $LABEL exited 3 (checkpoint does not match requested mode/key/n -- a real config mismatch, not a crash). NOT retrying -- fix the invocation or the checkpoint and re-run manually." >> "$SCRATCH/supervisor.log"
    exit 3
  fi
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] collision_run.sh: $LABEL exited $RC, retrying in 10s (resumes from checkpoint)" >> "$SCRATCH/supervisor.log"
  sleep 10
done

if [ "$IDX" = "idx" ]; then
  "$GEN" finalizeidx "$SCRATCH" "$PAIRS_CSV" "$C0"
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] collision_run.sh: $LABEL FINALIZEIDX done -- $PAIRS_CSV written, buckets NOT deleted. Confirm pairs, then run 'collision_gen cleanup $SCRATCH' manually." >> "$SCRATCH/supervisor.log"
else
  "$GEN" finalize "$SCRATCH" "$CSV" "$LABEL"
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] collision_run.sh: $LABEL FINALIZE done -- $CSV updated, buckets NOT deleted. Save results, then run 'collision_gen cleanup $SCRATCH' manually." >> "$SCRATCH/supervisor.log"
fi
