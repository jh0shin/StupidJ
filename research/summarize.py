"""Summarize 1 Hz RSS samples, transitions and Kotlin LSP definition responses."""

import collections
import pathlib
import re
import statistics
import sys

for arg in sys.argv[1:]:
    folder = pathlib.Path(arg)
    log = (folder / "probe.log").read_text()
    pid = int(re.search(r"pid (\d+)", log)[1])
    sums = collections.Counter()
    own = []
    for line in (folder / "allrss.log").read_text().splitlines():
        t, proc, parent, rss, cpu = line.split()
        sums[t] += int(rss)
        if int(proc) == pid:
            own.append(int(rss))
    print(
        arg,
        "peak GiB (LSP, total)",
        round(max(own) / 2**20, 2),
        round(max(sums.values()) / 2**20, 2),
    )
    switches = [int(i) for i in re.findall(r"switch . True (\d+)", log)]
    if switches:
        print("switch ms", switches, "median", statistics.median(switches))
    rows = [row.split("\t") for row in (folder / "replay.tsv").read_text().splitlines()]
    print(
        "match",
        collections.Counter(r[4] for r in rows),
        "previously ambiguous",
        sum(int(r[3]) > 1 for r in rows),
    )
    print(
        "ms median / p95",
        statistics.median(float(r[6]) for r in rows),
        sorted(float(r[6]) for r in rows)[int(len(rows) * 0.95)],
    )
    if "idle start" in log:
        samples = [
            line.split() for line in (folder / "allrss.log").read_text().splitlines()
        ]
        begin = int(samples[0][0]) + float(re.search(r"([\d.]+) idle start", log)[1])
        stable = [s for s in samples if begin + 30 < int(s[0]) < begin + 59]
        print(
            "idle last 30s mean combined %CPU",
            round(
                sum(float(s[-1]) for s in stable) / len(set(s[0] for s in stable)), 2
            ),
        )
