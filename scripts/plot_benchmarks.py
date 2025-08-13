import json
import sys
from pathlib import Path
import re
import matplotlib.pyplot as plt
import seaborn as sns


def main() -> None:
    streams = [1, 2, 4, 8, 16]

    local_bps = []
    global_bps = []

    for scope, out in (("local", local_bps), ("global", global_bps)):
        for s in streams:
            path = Path(f"data/iperf-{scope}.{s}.json")
            if not path.exists():
                raise FileNotFoundError(f"Missing required file: {path}")
            text = path.read_text(encoding="utf-8")
            if not text.strip():
                raise ValueError(f"Empty file: {path}")
            try:
                data = json.loads(text)
            except Exception as e:
                raise ValueError(f"Failed to parse {path}: {e}")
            bps = data.get("bits_per_second")
            if isinstance(bps, (int, float)):
                out.append(float(bps))
            else:
                raise KeyError(f"bits_per_second not found in {path}")

    print("streams:", streams)
    print("local_bps:", local_bps)
    print("global_bps:", global_bps)

    # Convert to GBps (bytes per second, decimal)
    local_gbps = [v / (8 * 1e9) for v in local_bps]
    global_gbps = [v / (8 * 1e9) for v in global_bps]

    # Plot with seaborn
    sns.set_theme()
    plt.figure()
    sns.lineplot(x=streams, y=local_gbps, label="local")
    sns.lineplot(x=streams, y=global_gbps, label="global")
    plt.xlabel("streams")
    plt.ylabel("throughput (GBps)")
    plt.title("Throughput vs Streams")
    plt.ylim(bottom=0)
    plt.legend()
    plt.savefig("png/iperf_throughput.png")


if __name__ == "__main__":
    main()
