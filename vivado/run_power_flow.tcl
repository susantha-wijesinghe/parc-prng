#!/usr/bin/env -S vivado -mode batch -source
# run_power_flow.tcl - Vivado synthesis, implementation and SAIF power flow
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT
# -----------------------------------------------------------------------------
# Activity-based power flow (non-interactive, project-mode Vivado batch
# script). For one design at a time: synthesize + implement on Artix-7
# XC7A35T-1CPG236C (same part/constraints/Vivado version for all four
# designs), then run a post-implementation *timing* simulation (SDF
# back-annotated) driven by a continuous-generation testbench, capture
# switching activity to a SAIF file (Vivado's own log_saif/open_saif/
# close_saif flow -- UG907), and feed that SAIF into report_power for an
# activity-based dynamic power figure.
#
# Usage (from the vivado/ directory):
#   vivado -mode batch -source run_power_flow.tcl -tclargs <design> <top> <rtl_files> <tb_top> <tb_file> <outdir>
#
#   <design>    short tag, e.g. "single", "dual", "ctr", "ofb"
#   <top>       synthesis top module name, e.g. "parc_rng_single"
#   <rtl_files> space-separated list of RTL source files (relative to ../HDL)
#   <tb_top>    simulation top module name, e.g. "tb_power_single"
#   <tb_file>   testbench file (relative to ../HDL)
#   <outdir>    directory for the project + reports (created if needed)
#
# Example:
#   vivado -mode batch -source run_power_flow.tcl -tclargs single parc_rng_single \
#       "prince_enc.v parc_rng_single.v" tb_power_single tb_power_single.v ../vivado_runs
# -----------------------------------------------------------------------------

set design    [lindex $argv 0]
set top       [lindex $argv 1]
set rtl_files [lindex $argv 2]
set tb_top    [lindex $argv 3]
set tb_file   [lindex $argv 4]
set outdir    [lindex $argv 5]

set part    "xc7a35tcpg236-1"
set hdl_dir "../HDL"

file mkdir $outdir
set outdir [file normalize $outdir]
set proj_name "${design}_proj"
set proj_dir  "$outdir/$proj_name"

puts "=== Vivado flow: design=$design top=$top part=$part ==="

create_project $proj_name $proj_dir -part $part -force

# --- Sources ---
set src_paths {}
foreach f $rtl_files {
    lappend src_paths "$hdl_dir/$f"
}
add_files -norecurse $src_paths
set_property top $top [current_fileset]
update_compile_order -fileset sources_1

add_files -fileset constrs_1 -norecurse "constraints.xdc"

add_files -fileset sim_1 -norecurse "$hdl_dir/$tb_file"
set_property top $tb_top [get_filesets sim_1]
update_compile_order -fileset sim_1

set_property target_simulator XSim [current_project]
# Do NOT let launch_simulation auto-run to completion (runtime=0 means
# "elaborate and load, then stop"). SAIF logging must be armed
# (open_saif/log_saif) *before* the simulation runs, or there is nothing
# live left to attach to by the time we call them. The
# open_saif/log_saif/run -all/close_saif sequence below does the actual run.
set_property -name {xsim.simulate.runtime} -value {0} -objects [get_filesets sim_1]

# --- Synthesis (out-of-context) ---
# These RTL modules have no board-level top wrapper (128-bit k0/k1 + 64-bit
# seed/out ports => 262 top-level ports for e.g. prince_ctr), far more than
# the XC7A35T-1CPG236C package's I/O count -- a normal top-level
# implementation fails IO placement ("overutilization"). Instead, each
# module is synthesized/implemented out-of-context (host I/O overhead is
# excluded from the reported figures): no I/O buffers are inserted, ports
# become plain
# top-level pins with no physical package placement, and place/route
# proceeds on the core logic only -- the standard technique for
# characterizing a bare RTL core's utilization/timing/power without a
# fabricated board integration.
set_property -name {STEPS.SYNTH_DESIGN.ARGS.MORE OPTIONS} -value {-mode out_of_context} -objects [get_runs synth_1]

launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    error "Synthesis failed for $design -- see $proj_dir/${proj_name}.runs/synth_1/runme.log"
}

open_run synth_1 -name synth_1
report_utilization -file "$outdir/${design}_util_synth.rpt"
close_design

# --- Implementation ---
launch_runs impl_1 -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    error "Implementation failed for $design -- see $proj_dir/${proj_name}.runs/impl_1/runme.log"
}

open_run impl_1
report_utilization -file "$outdir/${design}_util.rpt"
report_timing_summary -file "$outdir/${design}_timing.rpt" -max_paths 10
close_design

# --- Post-implementation timing simulation + SAIF capture ---
puts "=== $design: launching post-implementation timing simulation ==="
launch_simulation -mode post-implementation -type timing

set saif_path "$outdir/${design}_power.saif"
open_saif $saif_path
log_saif [get_objects -r *]
run -all
close_saif
close_sim

# --- Power report, fed with the captured SAIF ---
open_run impl_1
read_saif $saif_path
report_power -file "$outdir/${design}_power.rpt"

puts "=== $design: DONE. Reports in $outdir ==="

close_project
