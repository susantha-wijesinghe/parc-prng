# aggregate_nist.py - aggregates the ten-key NIST SP 800-22 reports
# Author: W.A. Susantha Wijesinghe
# Email: susantha@wyb.ac.lk
# Date: 15/10/2026
# SPDX-License-Identifier: MIT

import re, math, json
from pathlib import Path
from collections import defaultdict

# Layout: <BASE>/<mode>/key<N>/finalAnalysisReport.txt -- run this script
# from within results/nist/ (or adjust BASE below).
BASE = Path(__file__).resolve().parent
MODES = ["parc", "ctr", "ofb"]
NKEYS = 10

line_re = re.compile(
    r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+"
    r"(----|\d+\.\d+)\s+(\d+)/(\d+)\s+(?:\*\s+)?(\S+)\s*$"
)
# NIST STS prints a literal "*" between the proportion and test-name columns
# on any row outside its acceptable-proportion range (e.g.
# "95/100  *  NonOverlappingTemplate"); the optional "(?:\*\s+)?" group
# matches those rows.

def parse_report(path):
    """Return list of (test_name, passed, total, pvalue_or_None) in file order."""
    rows = []
    for line in open(path):
        m = line_re.match(line)
        if m:
            pval = m.group(11)
            pval = None if pval == "----" else float(pval)
            passed = int(m.group(12))
            total = int(m.group(13))
            name = m.group(14)
            rows.append((name, passed, total, pval))
    return rows

def wilson_ci(passed, total, z=1.96):
    if total == 0:
        return (0.0, 0.0)
    p = passed / total
    denom = 1 + z*z/total
    center = (p + z*z/(2*total)) / denom
    half = (z * math.sqrt(p*(1-p)/total + z*z/(4*total*total))) / denom
    return (max(0.0, center-half), min(1.0, center+half))

# Parse everything
data = {}  # mode -> key -> list of rows
for mode in MODES:
    data[mode] = {}
    for k in range(NKEYS):
        p = BASE / mode / f"key{k}" / "finalAnalysisReport.txt"
        data[mode][k] = parse_report(p)
        assert len(data[mode][k]) > 0, f"no rows parsed for {p}"

# sanity: same test-name sequence length across all 30 files
lengths = {f"{m}_{k}": len(data[m][k]) for m in MODES for k in range(NKEYS)}
uniq_lengths = set(lengths.values())
print("Row counts per report (should all match):", uniq_lengths)

ref_names = [r[0] for r in data["parc"][0]]
for m in MODES:
    for k in range(NKEYS):
        names = [r[0] for r in data[m][k]]
        if names != ref_names:
            print(f"MISMATCH in test ordering: {m}_key{k}")

# ---- Aggregate non-NonOverlappingTemplate tests: sum passed/total per test-name across 10 keys ----
print("\n=== Aggregate pass proportions per test per mode (summed across 10 keys) ===")
agg = defaultdict(lambda: defaultdict(lambda: [0,0]))  # mode -> test_name -> [passed,total]
# also track per-instance (for tests appearing multiple times per report like NOT, RandomExcursions) using a running index
per_instance_agg = defaultdict(lambda: defaultdict(lambda: [0,0]))  # mode -> (test_name, instance_idx) -> [passed,total]

for m in MODES:
    for k in range(NKEYS):
        counters = defaultdict(int)
        for (name, passed, total, pval) in data[m][k]:
            idx = counters[name]
            counters[name] += 1
            agg[m][name][0] += passed
            agg[m][name][1] += total
            per_instance_agg[m][(name, idx)][0] += passed
            per_instance_agg[m][(name, idx)][1] += total

for m in MODES:
    print(f"\n-- mode: {m} --")
    for name, (passed, total) in agg[m].items():
        lo, hi = wilson_ci(passed, total)
        print(f"  {name:28s} {passed:5d}/{total:<5d} = {passed/total:.4f}  95% CI [{lo:.4f}, {hi:.4f}]")

# ---- NonOverlappingTemplate: find low-proportion instances, and check pattern recurrence ----
print("\n=== NonOverlappingTemplate: per-instance min proportion within each key ===")
NOT_NAME = "NonOverlappingTemplate"
for m in MODES:
    print(f"\n-- mode: {m} --")
    for k in range(NKEYS):
        rows = [(i,p,t) for i,(name,p,t,pv) in enumerate(data[m][k]) if name==NOT_NAME]
        # need instance index among NOT rows only
        not_rows = [(idx, passed, total) for idx,(passed,total) in enumerate((p,t) for (name,p,t,pv) in data[m][k] if name==NOT_NAME)]
        mins = sorted(not_rows, key=lambda x: x[1])[:3]
        print(f"  key{k}: 3 lowest NOT instances (instance_idx, passed, total): {mins}")

print("\n=== NonOverlappingTemplate instance-77 (0-indexed 76) across all keys/modes ===")
for m in MODES:
    vals = []
    for k in range(NKEYS):
        not_list = [(p,t) for (name,p,t,pv) in data[m][k] if name==NOT_NAME]
        vals.append(not_list[76])  # 0-indexed 76 = "77th" pattern
    print(f"  {m}: instance#77 per key = {vals}")

# ---- Any NOT instance with proportion < 96/100 (minimum pass proportion for 100 sequences) ----
print("\n=== Any NonOverlappingTemplate instance below 96/100 in any single key ===")
not_below96_per_mode = defaultdict(int)
for m in MODES:
    for k in range(NKEYS):
        not_list = [(p,t) for (name,p,t,pv) in data[m][k] if name==NOT_NAME]
        for idx, (p,t) in enumerate(not_list):
            if t == 100 and p < 96:
                print(f"  {m} key{k} instance#{idx+1}: {p}/{t}")
                not_below96_per_mode[m] += 1

print("\n=== NonOverlappingTemplate instances <= 95/100, per mode (of 1480 each) ===")
for m in MODES:
    print(f"  {m}: {not_below96_per_mode[m]} / 1480")

print("\n=== Random Excursions / Variant sample-size (n) range per mode ===")
for m in MODES:
    re_ns = set()
    rev_ns = set()
    for k in range(NKEYS):
        for (name, passed, total, pval) in data[m][k]:
            if name == "RandomExcursions":
                re_ns.add(total)
            elif name == "RandomExcursionsVariant":
                rev_ns.add(total)
    print(f"  {m}: RandomExcursions n range {min(re_ns)}-{max(re_ns)} (values seen: {sorted(re_ns)})")
    print(f"       RandomExcursionsVariant n range {min(rev_ns)}-{max(rev_ns)} (values seen: {sorted(rev_ns)})")

# ---- Uniformity p-value check: how many uniformity p-values < 0.0001 (correct NIST threshold) across everything ----
print("\n=== Uniformity p-values < 0.0001 (correct NIST rejection threshold) ===")
count_low = 0
count_total_pv = 0
for m in MODES:
    for k in range(NKEYS):
        for (name, passed, total, pval) in data[m][k]:
            if pval is not None:
                count_total_pv += 1
                if pval < 0.0001:
                    count_low += 1
                    print(f"  {m} key{k} {name}: P_T={pval}")
print(f"Total uniformity p-values evaluated: {count_total_pv}, below 0.0001: {count_low}")

print("\n=== Uniformity p-values < 0.05, for context ===")
count_low05 = 0
for m in MODES:
    for k in range(NKEYS):
        for (name, passed, total, pval) in data[m][k]:
            if pval is not None and pval < 0.05:
                count_low05 += 1
print(f"Below 0.05: {count_low05} / {count_total_pv}")

print("\n=== Uniformity p-values per mode (n, <0.0001, <0.05) ===")
for m in MODES:
    n_m = low_m = low05_m = 0
    for k in range(NKEYS):
        for (name, passed, total, pval) in data[m][k]:
            if pval is not None:
                n_m += 1
                if pval < 0.0001:
                    low_m += 1
                if pval < 0.05:
                    low05_m += 1
    print(f"  {m}: n={n_m}  <0.0001: {low_m}  <0.05: {low05_m}")

# Save the full aggregate (passed/total per test per mode).
out = {}
for m in MODES:
    out[m] = {name: {"passed": v[0], "total": v[1]} for name, v in agg[m].items()}
with open(BASE / "nist_aggregate.json", "w") as f:
    json.dump(out, f, indent=2)
print("\nWrote nist_aggregate.json")
