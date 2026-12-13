"""Run from research/lab, with the disposable analysis clone and alt worktree only."""

import json
import os
import queue
import subprocess as sp
import threading
import time
from pathlib import Path

lab = Path.cwd()
root = lab / "analysis"
alt = lab / "alt"
server = next(lab.glob("server/*/bin/intellij-server"))
clock = time.monotonic
start = clock()


def log(*a):
    print(round(clock() - start, 2), *a, flush=True)


def git(*args):
    return sp.check_output(["git", "-C", root, *args]).decode().strip()


assert root.is_dir() and alt.is_dir() and root.parent.name == "lab"
assert not git("status", "--porcelain") and not sp.check_output(
    ["git", "-C", alt, "status", "--porcelain"]
)
assert git("rev-parse", "HEAD").startswith("0fcebb9")
assert sp.check_output(["git", "-C", alt, "rev-parse", "HEAD"]).decode().strip() == git(
    "rev-parse", "HEAD~2"
)
source = root / git("ls-files", "*AllKeysController.kt").splitlines()[0]
data = source.read_text()
doc = dict(uri=source.as_uri())
p = sp.Popen(
    [server, "--stdio"],
    cwd=root,
    stdin=sp.PIPE,
    stdout=sp.PIPE,
    stderr=open("server.log", "w"),
)
log("pid", p.pid)
messages = queue.Queue()


def read():
    try:
        while True:
            header = p.stdout.readline()
            if not header:
                return
            if not header.lower().startswith(b"content-length:"):
                continue
            length = int(header.split(b":")[1])
            while p.stdout.readline().strip():
                pass
            messages.put(json.loads(p.stdout.read(length)))
    finally:
        messages.put(None)


threading.Thread(target=read, daemon=True).start()
counter = 0


def send(**msg):
    raw = json.dumps(dict(jsonrpc="2.0", **msg)).encode()
    p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(raw) + raw)
    p.stdin.flush()


def notify(method, **params):
    send(method=method, params=params)


def request(method, params, timeout=180):
    global counter
    counter += 1
    send(method=method, params=params, id=counter)
    end = clock() + timeout
    while True:
        m = messages.get(timeout=max(0.01, end - clock()))
        if m is None:
            raise RuntimeError("server exited")
        if "method" not in m:
            if m["id"] == counter:
                if "error" in m:
                    log("error", str(m["error"])[:250])
                return m.get("result")
            continue
        op = m["method"]
        arg = m.get("params", {})
        if "id" in m:
            log("server request", op, str(arg)[:140])
            answer = None
            if op == "workspace/configuration":
                answer = [None] * len(arg["items"])
            if op == "workspace/workspaceFolders":
                answer = folders
            send(id=m["id"], result=answer)
        elif (
            op in ("window/showMessage", "window/logMessage") and arg.get("type", 4) < 3
        ):
            log(op, str(arg)[:210])


folders = [dict(uri=root.as_uri(), name="tolgee")]


def init():
    caps = dict(
        workspace=dict(
            workspaceFolders=True, didChangeWatchedFiles=dict(dynamicRegistration=True)
        ),
        textDocument=dict(
            definition=dict(linkSupport=True), synchronization=dict(didSave=True)
        ),
    )
    res = request(
        "initialize",
        dict(
            processId=os.getpid(),
            rootUri=root.as_uri(),
            workspaceFolders=folders,
            capabilities=caps,
            clientInfo=dict(name="Nano Editor", version="0.1"),
        ),
        420,
    )
    log("initialized", str(res)[:160])
    if not res:
        raise RuntimeError("initialize")
    notify("initialized")
    notify(
        "textDocument/didOpen",
        textDocument=dict(**doc, languageId="kotlin", version=1, text=data),
    )


def definition():
    i = data.index("keyService.getDisabledLanguages") + len("keyService.") + 1
    pos = dict(line=data[:i].count("\n"), character=i - data.rfind("\n", 0, i) - 1)
    t = clock()
    res = request("textDocument/definition", dict(textDocument=doc, position=pos))
    found = []
    for item in res if isinstance(res, list) else [res] if res else []:
        uri = item.get("uri") or item["targetUri"]
        span = item.get("range") or item["targetSelectionRange"]
        found.append((uri.split("/")[-1], span["start"]["line"] + 1))
    return found, round((clock() - t) * 1000)


def probe(line, timeout):
    t = clock()
    last = None
    while clock() - t < timeout:
        hits, ms = definition()
        if hits != last:
            log("definition", hits, ms, "ms")
        last = hits
        if hits == [("KeyService.kt", line)]:
            log(
                "correct after",
                round((clock() - t) * 1000),
                "ms",
                "repeat ms",
                [definition()[1] for _ in range(4)],
            )
            return True
        time.sleep(0.25 if hits else 1)
    return False


try:
    init()
    if not probe(669, 480):
        raise RuntimeError("no baseline")
    # Runs inside the probe with the same client and server process.
    paths = git(
        "diff", "--name-only", "--no-renames", "HEAD~2", "HEAD", "--", "*.kt"
    ).splitlines()
    assert source.relative_to(root).as_posix() not in paths
    original = {
        f: (root / f).read_bytes() if (root / f).exists() else None for f in paths
    }
    other = {f: (alt / f).read_bytes() if (alt / f).exists() else None for f in paths}
    buffers = os.getenv("NANO_SYNC", "buffer") == "buffer"
    version = 1
    extra = "fun nanoProbe(x: ImageUploadFacade) = x"
    notify(
        "textDocument/didChange",
        textDocument=dict(**doc, version=2),
        contentChanges=[dict(text=data + "\n" + extra + "\n")],
    )

    def check_added(label):
        pos = dict(
            line=data.count("\n") + 1, character=extra.index("ImageUploadFacade") + 1
        )
        res = request("textDocument/definition", dict(textDocument=doc, position=pos))
        items = res if isinstance(res, list) else [res] if res else []
        names = [
            (item.get("uri") or item["targetUri"]).split("/")[-1] for item in items
        ]
        log(
            "added type",
            label,
            names,
            names == (["ImageUploadFacade.kt"] if label == "A" else []),
        )

    check_added("A")
    if buffers:
        for name, contents in original.items():
            notify(
                "textDocument/didOpen",
                textDocument=dict(
                    uri=(root / name).as_uri(),
                    languageId="kotlin",
                    version=version,
                    text=contents.decode(),
                ),
            )

    def sync(state):
        global version
        version += 1
        events = []
        for name, content in state.items():
            path = root / name
            assert root in path.resolve().parents and not path.is_symlink()
            if content is None:
                path.unlink(missing_ok=True)
                kind = 3
            else:
                kind = 2 if path.exists() else 1
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(content)
            events.append(dict(uri=path.as_uri(), type=kind))
        if buffers:
            for name, content in state.items():
                notify(
                    "textDocument/didChange",
                    textDocument=dict(uri=(root / name).as_uri(), version=version),
                    contentChanges=[dict(text=(content or b"").decode())],
                )
        else:
            notify("workspace/didChangeWatchedFiles", changes=events)

    try:
        for seq in range(3):
            for label, state, line in [("B", other, 657), ("A", original, 669)]:
                t = clock()
                sync(state)
                log(
                    "sync",
                    label,
                    len(paths),
                    "files",
                    round((clock() - t) * 1000),
                    "ms",
                )
                ok = probe(line, 18)
                log("switch", label, ok, round((clock() - t) * 1000), "ms incl repeats")
                log(
                    "server RSS KiB",
                    sp.check_output(["ps", "-o", "rss=", "-p", str(p.pid)])
                    .decode()
                    .strip(),
                )
                check_added(label)
                if not ok:
                    break
            if not ok:
                break
    finally:
        if git("diff", "--name-only", "--", "*.kt"):
            sync(original)

    if buffers:
        for name in original:
            notify(
                "textDocument/didClose", textDocument=dict(uri=(root / name).as_uri())
            )
    # Replay the same controller sample used by the lightweight index benchmark.
    import statistics
    from collections import Counter
    from itertools import groupby
    from urllib.parse import unquote, urlparse

    def replay():
        rows = [
            s.split("\t") for s in (lab.parent / "calls.tsv").read_text().splitlines()
        ]
        timings, counts = [], Counter()
        with open("replay.tsv", "w") as out:
            for path, group in groupby(rows, key=lambda x: x[0]):
                file = root / path
                content = file.read_text()
                lines = content.splitlines()
                ref = dict(uri=file.as_uri())
                if file != source:
                    notify(
                        "textDocument/didOpen",
                        textDocument=dict(
                            **ref, languageId="kotlin", version=1, text=content
                        ),
                    )
                for _, row, typ, name, _, n in group:
                    idx = int(row) - 1
                    col = lines[idx].find("." + name + "(")
                    if col < 0:
                        counts["skipped"] += 1
                        continue
                    pos = dict(
                        line=idx,
                        character=len(lines[idx][: col + 2].encode("utf-16-le")) // 2,
                    )
                    t = clock()
                    raw = request(
                        "textDocument/definition", dict(textDocument=ref, position=pos)
                    )
                    ms = round((clock() - t) * 1000, 2)
                    timings.append(ms)
                    items = raw if isinstance(raw, list) else [raw] if raw else []
                    dest = ""
                    if len(items) == 1:
                        entry = items[0]
                        url = entry.get("uri") or entry["targetUri"]
                        target = Path(unquote(urlparse(url).path))
                        span = entry.get("range") or entry["targetSelectionRange"]
                        lineno = span["start"]["line"]
                        dest = target.name + ":" + str(lineno + 1)
                        kind = "single"
                        if root in target.parents and target.is_file():
                            txt = target.read_text().splitlines()
                            if (
                                target.stem == typ.split(".")[-1]
                                and name in txt[lineno]
                            ):
                                kind = "file+name"
                    else:
                        kind = "multiple" if items else "empty"
                    counts[kind] += 1
                    print(
                        path,
                        row,
                        name,
                        n,
                        kind,
                        dest,
                        ms,
                        sep="\t",
                        file=out,
                        flush=True,
                    )
                if file != source:
                    notify("textDocument/didClose", textDocument=ref)
        log(
            "sample",
            counts,
            "median",
            statistics.median(timings),
            "p95",
            sorted(timings)[int(0.95 * len(timings))],
        )

    replay()

    # Isolate receiver resolution in an unsaved buffer. No source file is saved.
    test = """package io.tolgee.api.v2.controllers
    class NanoService { fun foo() = 1 }
    class NanoRepositoryA { fun foo() = 2 }
    class NanoRepositoryB { fun foo() = 3 }
    class NanoCaller(val service: NanoService, val repositoryA: NanoRepositoryA, val repositoryB: NanoRepositoryB) {
      fun run() {
        service.foo()
        repositoryA.foo()
        repositoryB.foo()
      }
    }
    """

    def change(version, body):
        notify(
            "textDocument/didChange",
            textDocument=dict(**doc, version=version),
            contentChanges=[dict(text=body)],
        )

    change(3, test)
    try:
        for i in (6, 7, 8):
            pos = dict(line=i, character=test.splitlines()[i].index("foo") + 1)
            raw = request(
                "textDocument/definition", dict(textDocument=doc, position=pos)
            )
            log("receiver", test.splitlines()[i].strip(), str(raw)[:460])
    finally:
        change(4, data)

    idle = int(os.getenv("NANO_IDLE", "0"))
    if idle:
        log("idle start", idle)
        time.sleep(idle)
        log("after idle", definition())
finally:
    if p.poll() is None:
        try:
            request("shutdown", None, 10)
            notify("exit")
            p.wait(10)
        except Exception:
            p.terminate()
