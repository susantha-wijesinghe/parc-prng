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

## Figures in Tables 6 and 7 of the paper

Fmax is the reciprocal of the **data path delay** of the worst setup path in `<design>_timing.rpt` (the first path under "Max Delay Paths"). This is the method the paper uses. The conventional figure 1/(T − WNS), with T = 10 ns, also counts clock skew, setup time and clock uncertainty, and is 4 to 6 % lower. Both are listed below. Throughput is T = 64·Fmax / N_cycles, where N_cycles is measured by `HDL/tb_parc_single_latency.v`, `HDL/tb_parc_dual_latency.v` and `HDL/tb_ctr_ofb_latency.v` (start to valid, 100 blocks). Energy per bit is E = P_dyn·N_cycles / (64 · 100 MHz), with P_dyn the "Dynamic (W)" figure of `<design>_power.rpt`.

| Design | LUT | FF | Slice | WNS (ns) | Data path delay (ns) | Fmax = 1/DPD (MHz) | Fmax = 1/(T−WNS) (MHz) | N_cycles | T at 1/DPD (Mb/s) | T at 1/(T−WNS) (Mb/s) | P_dyn (W) | E (nJ/bit) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| single | 1054 | 597 | 366 | 2.628 | 7.083 | 141.18 | 135.65 | 39 | 231.7 | 222.6 | 0.048 | 0.293 |
| dual | 1524 | 859 | 534 | 2.431 | 7.280 | 137.36 | 132.12 | 22 | 399.6 | 384.3 | 0.062 | 0.213 |
| ctr | 898 | 468 | 347 | 1.976 | 7.531 | 132.78 | 124.63 | 21 | 404.7 | 379.8 | 0.043 | 0.141 |
| ofb | 898 | 468 | 300 | 3.100 | 6.647 | 150.44 | 144.93 | 21 | 458.5 | 441.7 | 0.043 | 0.141 |

These are post-implementation estimates (timing analysis and SAIF-based power analysis), not measurements on a board.

**PRINCE-CTR and PRINCE-OFB.** The two baselines come from separate runs with different top modules (`prince_ctr`, `prince_ofb`) and separate SAIF files (CTR: 1699/1699 nets matched; OFB: 1621/1621). They differ in their state update. CTR increments a 64-bit counter (`HDL/prince_ctr.v`, line 120: `ctr_r <= ctr_r + 64'd1`). OFB copies the cipher output into its feedback register (`HDL/prince_ofb.v`, line 120: `fb_r <= c_latched`). The increment is mapped onto 16 CARRY4 cells, which OFB does not have. Apart from those, the primitive counts are identical: LUT6 496, LUT5 217, LUT4 154, LUT3 61, LUT2 29 (898 LUT as Logic), and 468 FDRE. This is consistent with each design holding one 64-bit state register whose next-state logic has the same number of inputs per bit, with the carry chain absorbing the increment. No hierarchical utilization report was produced to confirm it cell by cell.

**SAIF header.** The `.saif` files give `(VERSION "2020.2")` in their header. That string is written by the Vivado simulator's SAIF writer. All files were produced with Vivado 2022.2, as the `.rpt` headers show (`Vivado v.2022.2 (lin64) Build 3671981`).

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
