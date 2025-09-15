#!/usr/bin/env python3
from __future__ import annotations

import re
from pathlib import Path
from typing import Dict, List, Tuple

import matplotlib.pyplot as plt
import seaborn as sns
import numpy as np
import os

RR_FILE_GLOB = "data/*TCP_RR"  # legacy flat mode (ignored in multi-VM mode)
KEYS = ["P50_LATENCY", "P90_LATENCY", "P99_LATENCY"]
KEY_LABELS = ["P50", "P90", "P99"]

LINE_RE = re.compile(r"^(P\d{2}_LATENCY)=(\d+(?:\.\d+)?)$")
NAME_RE = re.compile(r"netperf-(.+)\.TCP_RR$")


def parse_rr_file(path: Path) -> Dict[str, float]:
    vals: Dict[str, float] = {}
    for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        m = LINE_RE.match(line.strip())
        if m:
            key, val = m.group(1), float(m.group(2))
            vals[key] = val
    return vals


def label_from_filename(path: Path) -> str:
    m = NAME_RE.search(path.name)
    return m.group(1) if m else path.stem


def find_vm_dirs(root: Path) -> List[Path]:
    vm_dirs: List[Path] = []
    if not root.exists():
        return vm_dirs
    for p in sorted(root.iterdir()):
        if p.is_dir() and any(child.name.endswith("TCP_RR") for child in p.iterdir() if child.is_file()):
            vm_dirs.append(p)
    return vm_dirs


def plot_grouped(vm_data: Dict[str, Dict[str, List[float]]], outfile: str) -> None:
    vms = sorted(vm_data.keys())
    if not vms:
        return
    # Basic grouped bars: percentiles on x, bars grouped by (vm,scope)
    width = 0.8 / max(len(vms)*2, 1)
    x = np.arange(len(KEYS))
    plt.figure(figsize=(8,4), dpi=160)
    series = []  # (label, values)
    for vm in vms:
        for scope in ("local","global"):
            vals = vm_data[vm].get(scope)
            if vals:
                series.append((f"{vm}-{scope}", [v/1000.0 for v in vals]))
    n = len(series)
    if n == 0:
        return
    if n <= 20:
        palette = sns.color_palette("tab20", n)
    else:
        palette = sns.color_palette("husl", n)
    idx = 0
    for (label, vals), color in zip(series, palette):
        pos = x + idx*width
        plt.bar(pos, vals, width=width, label=label, color=color, edgecolor='black', linewidth=0.2)
        idx += 1
    plt.xticks(x + (width*idx)/2 - width, KEY_LABELS)
    plt.ylabel("Latency (ms)")
    plt.title("TCP RR Latency (multi-VM)")
    plt.grid(True, linestyle=':', axis='y', alpha=0.4)
    # Legend back inside plot (original behavior)
    plt.legend(fontsize=7, ncol=2)
    plt.ylim(bottom=0)
    plt.tight_layout()
    Path('png').mkdir(exist_ok=True)
    plt.savefig(outfile, dpi=160)

def main() -> None:
    root = Path("data")
    vm_dirs = find_vm_dirs(root)
    if not vm_dirs:
        print("No VM directories with TCP_RR data found; no plot generated.")
        return
    vm_data: Dict[str, Dict[str, List[float]]] = {}
    for vm in vm_dirs:
        local_file = next((p for p in vm.iterdir() if p.name.startswith("netperf-local") and p.name.endswith("TCP_RR")), None)
        global_file = next((p for p in vm.iterdir() if p.name.startswith("netperf-global") and p.name.endswith("TCP_RR")), None)
        entry: Dict[str, List[float]] = {}
        if local_file and local_file.is_file():
            vals = parse_rr_file(local_file)
            if all(k in vals for k in KEYS):
                entry['local'] = [vals[k] for k in KEYS]
        if global_file and global_file.is_file():
            vals = parse_rr_file(global_file)
            if all(k in vals for k in KEYS):
                entry['global'] = [vals[k] for k in KEYS]
        if entry:
            vm_data[vm.name] = entry
    plot_grouped(vm_data, "png/rr_latency_bar_multi.png")


if __name__ == "__main__":
    main()
