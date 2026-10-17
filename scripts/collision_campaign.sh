#!/bin/sh
# collision_campaign.sh - orchestrator for the collision-test campaign
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT
#
# Queue: parc/key0, ctr/key0, parc/key1 (index-tracking), in that order,
# one at a time. ofb/key0, ctr/key1 and ofb/key1 are not queued; any of
# them can be run with, e.g.:
#   scripts/collision_run.sh ofb <k0> <k1> <c0> <f0> 17179869184 ofb_key0
# (keys/seeds below, same key0/key1 row as results/nist/README.md).
#
# Resume-safe for EITHER kind of interruption:
#  - orchestrator-only killed (this script's own PID), underlying run(s)
#    still alive: detected via pgrep, this script just waits for them
#    rather than starting a duplicate.
#  - everything died (crash/power cut): detected via the absence of a
#    matching process, this script (re)starts the run through
#    collision_run.sh, which itself resumes from the last on-disk checkpoint,
#    not from block 0.
# Either way, the resume command is just: scripts/collision_campaign.sh
#
# Environment: PARC_REPO and COLLISION_SCRATCH as in collision_run.sh. The campaign
# log and gate result are written to $COLLISION_SCRATCH.

set -u
REPO="${PARC_REPO:-$(cd "$(dirname "$0")/.." && pwd)}"
SCRATCH_ROOT="${COLLISION_SCRATCH:-$HOME/collision_scratch}"
export PARC_REPO="$REPO" COLLISION_SCRATCH="$SCRATCH_ROOT"
mkdir -p "$SCRATCH_ROOT"
cd "$REPO" || exit 1

N=17179869184  # 2^34
RESULTS="$REPO/results/collision/results.csv"
LOG="$SCRATCH_ROOT/collision_campaign.log"

K0_0=bcd7fb5e6967d9e8; K1_0=77fb2c0a9f29f78f; C0_0=583e4eeaaac45350; F0_0=becccfc892529f2f
K0_1=0063bb62d4ca91d7; K1_1=59973a93bdfec7ce; C0_1=bd414344bf0cdf4a; F0_1=49b0761aa1aa2a9b

already_done() {
  # plain mode: a run is done if its label appears in column 1 of results.csv.
  # idx mode: done once its per-pair CSV exists (written by finalizeidx --
  # see collision_run.sh). Either way this is "finalize has produced its output
  # file"; confirming and cleaning up remain separate, manual steps.
  LBL="$1"; IDXFLAG="${2:-}"
  if [ "$IDXFLAG" = "idx" ]; then
    [ -f "$REPO/results/collision/${LBL}_pairs.csv" ]
  else
    grep -q "^$LBL," "$RESULTS" 2>/dev/null
  fi
}

is_running() {
  # matches the exact collision_gen invocation for this mode+label; idx-mode
  # runs show up as "collision_gen runidx ...", not "... run ...".
  MD="$1"; LBL="$2"; IDXFLAG="${3:-}"
  CMD="run"
  [ "$IDXFLAG" = "idx" ] && CMD="runidx"
  pgrep -f "collision_gen $CMD $MD .* $SCRATCH_ROOT/$LBL " >/dev/null 2>&1
}

run_or_wait() {
  MODE="$1"; K0="$2"; K1="$3"; C0="$4"; F0="$5"; LABEL="$6"; IDXFLAG="${7:-}"
  if already_done "$LABEL" "$IDXFLAG"; then
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: $LABEL already finalized, skipping" >> "$LOG"
    return
  fi
  if is_running "$MODE" "$LABEL" "$IDXFLAG"; then
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: $LABEL already running independently -- waiting for it rather than starting a second copy" >> "$LOG"
    while ! already_done "$LABEL" "$IDXFLAG"; do sleep 30; done
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: $LABEL finished (was already running)" >> "$LOG"
    return
  fi
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: starting/resuming $LABEL${IDXFLAG:+ ($IDXFLAG)}" >> "$LOG"
  "$REPO/scripts/collision_run.sh" "$MODE" "$K0" "$K1" "$C0" "$F0" "$N" "$LABEL" "$IDXFLAG"
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: $LABEL finalize step done -- buckets NOT deleted (manual step)" >> "$LOG"
}

# Statistical gate: once parc_key0 finalizes,
# check its observed collision count against the random-function Poisson
# expectation (N(N-1)/2^65 ~ 8). If the one-sided tail probability of a
# count at least as extreme is below 0.01, do NOT start parc_key1 -- let
# ctr_key0 run and record its result regardless, then stop and wait.
gate_check_parc_key0() {
  GATE_FILE="$SCRATCH_ROOT/collision_gate_result.txt"
  if [ -f "$GATE_FILE" ]; then
    return  # already evaluated (e.g. this script restarted after the gate ran)
  fi
  ROW=$(grep "^parc_key0," "$RESULTS")
  OBSERVED=$(echo "$ROW" | cut -d, -f5)
  GATE_OUT=$(python3 "$REPO/scripts/poisson_gate.py" "$OBSERVED" "$N")
  GATE_RC=$?
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: GATE on parc_key0 -- $GATE_OUT" >> "$LOG"
  if [ $GATE_RC -eq 0 ]; then
    echo "OK: $GATE_OUT" > "$GATE_FILE"
  else
    echo "BLOCK: $GATE_OUT" > "$GATE_FILE"
  fi
}

run_or_wait parc "$K0_0" "$K1_0" "$C0_0" "$F0_0" parc_key0
gate_check_parc_key0
run_or_wait ctr  "$K0_0" "$K1_0" "$C0_0" "$F0_0" ctr_key0

if grep -q "^BLOCK:" "$SCRATCH_ROOT/collision_gate_result.txt" 2>/dev/null; then
  echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: GATE BLOCKED parc_key1 -- stopping. See $SCRATCH_ROOT/collision_gate_result.txt" >> "$LOG"
  exit 0
fi

# parc_key1 runs in index-tracking mode: finalize reports every colliding
# pair's (i,j,distance,value), not just a count, in
# results/collision/parc_key1_pairs.csv (not cleaned up automatically).
run_or_wait parc "$K0_1" "$K1_1" "$C0_1" "$F0_1" parc_key1 idx

echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] campaign: QUEUE COMPLETE (parc_key0, ctr_key0, parc_key1-idx)" >> "$LOG"
