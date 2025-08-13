#!/usr/bin/env python3
from __future__ import annotations

import re
from pathlib import Path
from typing import Dict, List

import matplotlib.pyplot as plt
import numpy as np

CRR_FILE_GLOB = "data/*TCP_CRR"
KEYS = ["P50_LATENCY", "P90_LATENCY", "P99_LATENCY"]
KEY_LABELS = ["P50", "P90", "P99"]

LINE_RE = re.compile(r"^(P\d{2}_LATENCY)=(\d+(?:\.\d+)?)$")
NAME_RE = re.compile(r"netperf-(.+)\.TCP_CRR$")


def parse_crr_file(path: Path) -> Dict[str, float]:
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


def main() -> None:
    files: List[Path] = [
        p for p in Path.cwd().glob(CRR_FILE_GLOB)
        if p.is_file() and \
           all(part not in {".venv", "__pycache__", ".git"} for part in p.parts)
    ]

    if not files:
        print(f"No files found for pattern: {CRR_FILE_GLOB}")
        return

    series_labels: List[str] = []
    series_values: List[List[float]] = []

    for f in sorted(files):
        vals = parse_crr_file(f)
        if not all(k in vals for k in KEYS):
            print(f"Skipping (missing keys): {f}")
            continue
        series_labels.append(label_from_filename(f))
        series_values.append([vals[k] / 1000.0 for k in KEYS])

    if not series_values:
        print("No valid CRR files parsed.")
        return

    # Grouped bar chart: x-axis percentiles, each series is a file (e.g., local/global)
    n_groups = len(KEYS)
    n_series = len(series_values)
    x = np.arange(n_groups)
    width = min(0.8 / n_series, 0.35)
    offset = (n_series - 1) * width / 2

    plt.figure(figsize=(8, 5), dpi=200)
    palette = {"global": "tab:blue", "local": "tab:orange"}

    for i, (series_label, vals) in enumerate(zip(series_labels, series_values)):
        label_lower = series_label.lower()
        display_label = "cross-cluster" if label_lower == "global" else ("local" if label_lower == "local" else series_label)
        bars = plt.bar(
            x + i * width - offset,
            vals,
            width=width,
            label=display_label,
            color=palette.get(label_lower),
        )
        for bar, v in zip(bars, vals):
            plt.text(bar.get_x() + bar.get_width() / 2, bar.get_height(), f"{v:.2f}",
                     ha="center", va="bottom", fontsize=8)

    plt.xticks(x, KEY_LABELS, fontsize=10)
    plt.ylabel("Latency (ms)", fontsize=12)
    plt.title("TCP CRR: Connect + Request-Response Latency", fontsize=14)
    ax = plt.gca()
    ax.set_axisbelow(True)
    ax.grid(True, linestyle=":", alpha=0.4)
    plt.legend(loc="upper right", fontsize=10)
    plt.tight_layout()
    out = Path("png/crr_latency_bar.png")
    plt.savefig(out, dpi=200)
    print(f"Saved plot to {out}")


if __name__ == "__main__":
    main()
