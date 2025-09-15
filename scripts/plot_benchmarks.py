import json
import sys
from pathlib import Path
import re
import os
from typing import List, Dict, Tuple
import matplotlib.pyplot as plt
import seaborn as sns

def load_series(base: Path, streams: List[int]) -> Tuple[List[float], List[float]]:
    """Load local + global bits_per_second arrays from a directory (base=data or data/<vm>)."""
    local_bps: List[float] = []
    global_bps: List[float] = []
    for scope, out in (("local", local_bps), ("global", global_bps)):
        for s in streams:
            path = base / f"iperf-{scope}.{s}.json"
            if not path.exists():
                raise FileNotFoundError(f"Missing required file: {path}")
            text = path.read_text(encoding="utf-8")
            if not text.strip():
                raise ValueError(f"Empty file: {path}")
            try:
                data = json.loads(text)
            except Exception as e:  # pragma: no cover
                raise ValueError(f"Failed to parse {path}: {e}")
            bps = data.get("bits_per_second")
            if isinstance(bps, (int, float)):
                out.append(float(bps))
            else:
                raise KeyError(f"bits_per_second not found in {path}")
    return local_bps, global_bps


def detect_vm_dirs(root: Path, streams: List[int]) -> List[Path]:
    """Return subdirectories in data/ that appear to contain per-VM iperf outputs."""
    vm_dirs: List[Path] = []
    if not root.exists():
        return vm_dirs
    for p in sorted(root.iterdir()):
        if not p.is_dir():
            continue
        # Require at least iperf-local.1.json (first stream) to treat as VM dir
        if (p / f"iperf-local.{streams[0]}.json").exists():
            vm_dirs.append(p)
    return vm_dirs

def plot_multi_vm(streams: List[int], vm_data: Dict[str, Dict[str, List[float]]]) -> None:
    """Really simple multi-VM plot: one line per (vm,scope)."""
    if not vm_data:
        return
    plt.figure(figsize=(8, 5), dpi=160)
    # Collect series first to assign unique colors deterministically
    series = []  # list of (label, data, style)
    for vm in sorted(vm_data.keys()):
        local = vm_data[vm].get("local")
        glob = vm_data[vm].get("global")
        if local:
            series.append((f"{vm} local", [x / (8*1e9) for x in local], '-o'))
        if glob:
            series.append((f"{vm} global", [x / (8*1e9) for x in glob], '--o'))
    n = len(series)
    if n == 0:
        return
    # Use a large categorical palette; fall back to husl if many lines
    base_n = 20
    if n <= base_n:
        palette = sns.color_palette("tab20", n)
    else:
        palette = sns.color_palette("husl", n)
    for idx, (label, data, style) in enumerate(series):
        plt.plot(streams, data, style, color=palette[idx], linewidth=1.2, markersize=4, label=label)
    plt.xscale('log', base=2)
    plt.xlabel('Streams')
    plt.ylabel('Throughput (GB/s)')
    plt.grid(True, linestyle=':', alpha=0.4)
    plt.title('TCP Throughput (multi-VM)')
    # Legend back inside plot
    plt.legend(fontsize=8, ncol=2)
    plt.ylim(0, 2.3)
    plt.tight_layout()
    Path('png').mkdir(exist_ok=True)
    plt.savefig('png/iperf_throughput_multi.png', dpi=160)


def main() -> None:
    streams = [1, 2, 4, 8, 16]
    root = Path("data")

    vm_dirs = detect_vm_dirs(root, streams)

    if not vm_dirs:
        print("No VM subdirectories found in data/. No multi-VM plot generated.")
        return
    vm_data: Dict[str, Dict[str, List[float]]] = {}
    for vm_dir in vm_dirs:
        try:
            local_bps, global_bps = load_series(vm_dir, streams)
        except Exception as e:
            print(f"Skipping {vm_dir.name}: {e}")
            continue
        vm_data[vm_dir.name] = {"local": local_bps, "global": global_bps}
    if not vm_data:
        print("No valid VM directories produced data. Nothing plotted.")
        return
    plot_multi_vm(streams, vm_data)


if __name__ == "__main__":
    main()
