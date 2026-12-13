"""Render medians from two paired LSP runs."""

import json
import math
from pathlib import Path
from statistics import median

root = Path("research/measurements/stages")
data = {}
for mode in ("before", "cached", "after"):
    data[mode] = []
    for folder in [root] if mode == "cached" else [root, root / "reverse"]:
        rows = [
            json.loads(x) for x in (folder / (mode + ".jsonl")).read_text().splitlines()
        ]
        assert len(rows) == 37
        assert [r["phase"] for r in rows] == ["first"] + ["warm"] * 30 + ["switch"] * 6
        assert [r["line"] for r in rows] == [669] * 31 + [657, 669] * 3
        assert all(r["attempt"] == 0 for r in rows)
        data[mode].extend(rows)

print("| 측정 구간 (ms) | 기존 | Python 캐시 | Rust 적용 |")
print("|---|---:|---:|---:|")
for phase, label in [("first", "최초"), ("warm", "반복"), ("switch", "전환")]:
    for key in (
        "total",
        "p95",
        "max",
        "repo",
        "watch",
        "ls_files",
        "parse",
        "status",
        "hash",
        "diff",
        "open",
        "copy",
        "notify",
        "pipe_subset",
        "initialize",
        "source",
        "definition",
        "verify",
    ):
        if key in ("p95", "max") and phase == "first":
            continue
        values = []
        for rows in data.values():
            times = [r["ms"] for r in rows if r["phase"] == phase]
            field = "total" if key in ("p95", "max") else key
            if not any(field in t for t in times):
                values.append("–")
                continue
            samples = sorted(t.get(field, 0) for t in times)
            result = median(samples)
            if key == "p95":
                result = samples[math.ceil(len(samples) * 0.95) - 1]
            elif key == "max":
                result = samples[-1]
            values.append(f"{result:.3f}")
        if any(v != "–" for v in values):
            print(f"| {label} {key} | " + " | ".join(values) + " |")
