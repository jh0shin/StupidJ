"""Run from project root after building, using the same JSON pipe as Swift."""
import json
import statistics
import subprocess
import time
from pathlib import Path

res = Path("StupidJ.app/Contents/Resources").resolve()
lab = Path((res / "lab-path").read_text())
reference = Path("research/measurements/rust-lsp/jetbrains.tsv")
p = subprocess.Popen(
    [res / "python", "-I", "-u", res / "semantic.py", lab],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, cwd=res,
)


def lookup(tree, path, row, symbol):
    root = lab / tree
    text = (root / path).read_text()
    line = text.splitlines()[row - 1]
    col = len(line[:line.index(symbol) + 1].encode("utf-16-le")) // 2
    item = dict(root=str(root), path=path, text=text,
                position=dict(line=row - 1, character=col))
    start = time.monotonic()
    print(json.dumps(item), file=p.stdin, flush=True)
    reply = json.loads(p.stdout.readline())
    assert "error" not in reply, reply
    return reply, (time.monotonic() - start) * 1000


try:
    controller = "backend/api/src/main/kotlin/io/tolgee/api/v2/controllers/AllKeysController.kt"
    service = "backend/data/src/main/kotlin/io/tolgee/service/key/KeyService.kt"
    for tree, line in [("analysis", 669), ("alt", 657), ("analysis", 669)]:
        reply, ms = lookup(tree, controller, 67, ".getDisabledLanguages(")
        print(tree, round(ms, 2), reply["message"], flush=True)
        assert [(h["path"], h["line"]) for h in reply["hits"]] == [(service, line)], reply
        # Leave the changing target open before switching the next time.
        lookup(tree, service, line, "getDisabledLanguages")
    elapsed, mismatches = [], []
    for record in reference.read_text().splitlines():
        path, row, name, _, _, expected, _ = record.split("\t")
        reply, ms = lookup("analysis", path, int(row), "." + name + "(")
        elapsed.append(ms)
        actual = [Path(h["path"]).name + ":" + str(h["line"]) for h in reply["hits"]]
        if actual != [expected]:
            mismatches.append((row, name, expected, actual))
    print(len(elapsed), "median ms", statistics.median(elapsed),
          "mismatches", len(mismatches), mismatches[:5])
    assert len(elapsed) == 613 and not mismatches
finally:
    p.stdin.close()
    p.wait(timeout=30)
    p.stdout.close()
