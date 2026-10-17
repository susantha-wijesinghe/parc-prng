#!/usr/bin/env bash
# run_all_designs.sh - runs the Vivado flow for all four designs
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT
# Runs the single, dual, ctr and ofb designs sequentially through
# run_power_flow.tcl (synth -> OOC impl -> post-impl timing sim -> SAIF ->
# report_power). Sequential, to keep memory headroom and logs unambiguous;
# about 4 minutes per design.
set -e
cd "$(dirname "$0")"
mkdir -p ../vivado_runs

run_one () {
    local design="$1" top="$2" rtl="$3" tbtop="$4" tbfile="$5"
    echo "##### BATCH: starting $design #####"
    rm -rf "../vivado_runs/${design}_proj"
    vivado -mode batch -source run_power_flow.tcl \
        -tclargs "$design" "$top" "$rtl" "$tbtop" "$tbfile" ../vivado_runs \
        > "../vivado_runs/${design}_flow.log" 2>&1
    echo "##### BATCH: $design flow script exited with $? #####"
}

run_one single parc_rng_single "prince_enc.v parc_rng_single.v" tb_power_single tb_power_single.v
run_one dual   parc_rng_dual   "prince_enc.v parc_rng_dual.v"   tb_power_dual   tb_power_dual.v
run_one ctr    prince_ctr      "prince_enc.v prince_ctr.v"      tb_power_ctr    tb_power_ctr.v
run_one ofb    prince_ofb      "prince_enc.v prince_ofb.v"      tb_power_ofb    tb_power_ofb.v

echo "##### BATCH: ALL FOUR DESIGNS DONE #####"
