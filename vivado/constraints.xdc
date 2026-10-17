# constraints.xdc - 100 MHz clock constraint for all four designs
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT
# Shared clock constraint for the Vivado flow (vivado/run_power_flow.tcl).
# All four designs (parc_rng_single, parc_rng_dual, prince_ctr, prince_ofb)
# share the port name 'clk' and are constrained identically at 100 MHz
# (post-route Fmax is read from the timing report, not re-constrained to it).
create_clock -period 10.000 -name clk [get_ports clk]
