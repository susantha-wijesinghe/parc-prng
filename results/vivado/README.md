# Vivado synthesis, timing and power reports

Reports for the four designs (PARC single-core, PARC dual-core, PRINCE-CTR and PRINCE-OFB), all produced by the same flow, `vivado/run_power_flow.tcl`: Vivado 2022.2, part `xc7a35tcpg236-1` (Artix-7 XC7A35T-1CPG236C), out-of-context synthesis and implementation, and a 100 MHz clock constraint (`vivado/constraints.xdc`). Dynamic power is an activity-based estimate. Switching activity is captured to a SAIF file during the SDF-annotated post-implementation timing simulation of 2000 continuously generated blocks (`HDL/tb_power_<design>.v`), and that file is given to `report_power`.

## Layout

Each of `ctr/`, `ofb/`, `single/` and `dual/` contains:

| File | Contents |
|---|---|
| `<design>_util_synth.rpt` | `report_utilization` on the synthesized netlist |
| `<design>_util.rpt` | `report_utilization` on the routed netlist (the LUT, FF and slice figures) |
| `<design>_timing.rpt` | `report_timing_summary` on the routed design (the data-path delay gives Fmax) |
| `<design>_power.rpt` | `report_power` using the captured SAIF |
| `<design>_power.saif` | switching activity from the post-implementation timing simulation |

## How the files were produced

```
cd vivado
mkdir -p ../vivado_runs
vivado -mode batch -source run_power_flow.tcl -tclargs ctr    prince_ctr      "prince_enc.v prince_ctr.v"      tb_power_ctr    tb_power_ctr.v    ../vivado_runs
vivado -mode batch -source run_power_flow.tcl -tclargs single parc_rng_single "prince_enc.v parc_rng_single.v" tb_power_single tb_power_single.v ../vivado_runs
vivado -mode batch -source run_power_flow.tcl -tclargs dual   parc_rng_dual   "prince_enc.v parc_rng_dual.v"   tb_power_dual   tb_power_dual.v   ../vivado_runs
vivado -mode batch -source run_power_flow.tcl -tclargs ofb    prince_ofb      "prince_enc.v prince_ofb.v"      tb_power_ofb    tb_power_ofb.v    ../vivado_runs
```

`vivado/run_all_designs.sh` runs all four commands in sequence. The reports are written to `vivado_runs/`.

In the `.rpt` headers, the host name has been replaced with `<host>` and the local output directory with `<run_dir>`.
