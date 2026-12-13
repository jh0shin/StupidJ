"""Run from the workspace using .venv/bin/python -m Tests.tolgee."""
import os
import re
import sqlite3
from collections import Counter
from pathlib import Path

from Sources.engine import index, lookup

sample = Path("research/calls.tsv").read_text().splitlines()
os.chdir("research/tolgee")
db = sqlite3.connect(":memory:")
print("Files parsed:", index(db))
counts = Counter()
for row in sample:
    path, line, service, name, *_ = row.split("\t")
    source = Path(path).read_text().splitlines()[int(line)-1]
    match = re.search(r"(\w+)\." + re.escape(name) + r"\(",source)
    if not match:
        counts["skipped"] += 1
        continue
    hits = lookup(db,path,name,match[1])
    if not hits:
        counts["missing"] += 1
    elif len(hits)>1:
        counts["multiple"] += 1
    else:
        owner = hits[0]["title"].split(".")[0]
        counts["single matching class" if owner == service.split(".")[-1] else "single other"] += 1
print(counts)
