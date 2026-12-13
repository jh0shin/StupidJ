"""One JSON-lines client, one private mirror, at most one Kotlin LSP process."""

import fcntl
import hashlib
import json
import os
from pathlib import Path
import queue
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlparse, unquote

SOURCE = (".kt", ".java")
BUILD = (
    ".gradle",
    ".kts",
    ".toml",
    ".lockfile",
    "gradle.properties",
    "pom.xml",
    "gradle-wrapper.jar",
    "gradle-wrapper.properties",
    ".java-version",
)


def git(root, *args):
    r = subprocess.run(["git", "-C", str(root), *args], capture_output=True, timeout=30)
    if r.returncode:
        raise RuntimeError(r.stderr.decode(errors="replace")[:300])
    return r.stdout.decode()


def regular(root, name):
    path = root / name
    if not path.is_relative_to(root) or path.resolve() != path:
        raise ValueError("Unsafe mirror path: " + name)
    return path


class Timings:
    def __init__(self):
        self.start = self.last = time.perf_counter()
        self.ms = {}

    def mark(self, key):
        now = time.perf_counter()
        self.ms[key] = self.ms.get(key, 0) + (now - self.last) * 1000
        self.last = now


def index_key(root):
    # Linked worktrees have their own index. Fall back to Git for unusual layouts.
    marker = root / ".git"
    try:
        directory = marker
        if marker.is_file():
            pointer = marker.read_text().rstrip("\n")
            if not pointer.startswith("gitdir: "):
                return None
            directory = (root / pointer[8:]).resolve()
        index = (directory / "index").stat()
        return (
            root,
            directory,
            index.st_dev,
            index.st_ino,
            index.st_size,
            index.st_ctime_ns,
            index.st_mtime_ns,
        )
    except (OSError, UnicodeError):
        return None


def tracked(root, timer):
    paths = {}
    records = git(root, "ls-files", "-sz")
    timer.mark("ls_files")
    for record in records.split("\0"):
        if not record:
            continue
        meta, name = record.split("\t", 1)
        mode, oid, stage = meta.split()
        if stage != "0":
            raise ValueError("Resolve merge conflicts before using Kotlin LSP")
        if mode.startswith("100"):
            paths[name] = mode + oid
    timer.mark("parse")
    return paths


def snapshot(root, timer, paths):
    status = git(
        root,
        "--no-optional-locks",
        "status",
        "--porcelain=v1",
        "-z",
        "--no-renames",
        "-uall",
    )
    timer.mark("status")
    if status:
        paths = paths.copy()
    for record in status.split("\0"):
        if not record:
            continue
        name = record[3:]
        if record[:2] == "??" and not name.endswith(SOURCE + BUILD):
            continue
        path = regular(root, name)
        if not path.is_file():
            paths.pop(name, None)
        else:
            paths[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    timer.mark("hash")
    return paths


class Server:
    def __init__(self, root, lab):
        self.root = root
        self.lab = lab
        self.versions = {}
        self.inbox = queue.Queue()
        self.counter = 0
        self.failure = None
        self.folders = [dict(uri=root.as_uri(), name=root.name)]
        self.lock = threading.Lock()
        self.pipe_ms = 0.0
        env = os.environ.copy()
        env["IJ_JAVA_OPTIONS"] = "-Xmx1152m -XX:ActiveProcessorCount=4"
        env["GRADLE_USER_HOME"] = str(lab / "gradle")
        env["JAVA_HOME"] = os.getenv("NANO_JAVA_HOME", str(lab / "java"))
        env["PATH"] = (
            f"{env['JAVA_HOME']}/bin:{lab}/docker:/opt/homebrew/bin:/usr/local/bin:"
            + env["PATH"]
        )
        backend = os.getenv("NANO_KOTLIN_SERVER", "kotlin-analyzer")
        self.backend = backend
        self.batch = backend == "kotlin-analyzer"
        self.ready = threading.Event()
        self.partial = False
        if self.batch:
            exe = lab / "server/kotlin-analyzer-1.3.0"
        elif backend == "jetbrains":
            exe = next(lab.glob("server/*/bin/intellij-server"), None)
        else:
            raise ValueError("Unknown NANO_KOTLIN_SERVER")
        if not exe or not os.access(exe, os.X_OK):
            raise RuntimeError(f"{backend} missing · run ./setup-lsp.sh")
        self.proc = subprocess.Popen(
            [exe] if self.batch else [exe, "--stdio"],
            cwd=root,
            env=env,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        threading.Thread(target=self.read, daemon=True).start()

    def send(self, **body):
        data = json.dumps(dict(jsonrpc="2.0", **body)).encode()
        with self.lock:
            start = time.perf_counter()
            self.proc.stdin.write(b"Content-Length: %d\r\n\r\n" % len(data) + data)
            self.proc.stdin.flush()
            self.pipe_ms += (time.perf_counter() - start) * 1000

    def read(self):
        stream = self.proc.stdout
        try:
            while True:
                line = stream.readline()
                if not line:
                    return
                if not line.lower().startswith(b"content-length:"):
                    continue
                size = int(line.split(b":")[1])
                while stream.readline().strip():
                    pass
                msg = json.loads(stream.read(size))
                op = msg.get("method")
                if not op:
                    self.inbox.put(msg)
                elif "id" in msg:
                    answer = None
                    if op == "window/workDoneProgress/create" and str(
                        msg["params"]["token"]
                    ).startswith("kotlin-analyzer/ready/"):
                        self.ready.set()
                    if op == "workspace/configuration":
                        answer = [None] * len(msg["params"]["items"])
                    if op == "workspace/workspaceFolders":
                        answer = self.folders
                    self.send(id=msg["id"], result=answer)
                elif op in ("window/showMessage", "window/logMessage"):
                    arg = msg["params"]
                    if self.batch and "couldn't export" in arg.get("message", ""):
                        self.partial = True
                    if (
                        arg.get("type") == 1
                        and "import" in arg.get("message", "").lower()
                    ):
                        self.failure = arg["message"][:300]
        finally:
            self.inbox.put(None)

    def request(self, op, params, timeout=45):
        self.counter += 1
        self.send(method=op, params=params, id=self.counter)
        deadline = time.monotonic() + timeout
        while True:
            try:
                msg = self.inbox.get(timeout=max(0.01, deadline - time.monotonic()))
            except queue.Empty:
                raise TimeoutError("Kotlin LSP timed out")
            if msg is None:
                raise RuntimeError("Kotlin LSP exited")
            if msg["id"] == self.counter:
                if "error" in msg:
                    raise RuntimeError(str(msg["error"])[:250])
                return msg.get("result")

    def initialize(self):
        self.request(
            "initialize",
            dict(
                processId=os.getpid(),
                rootUri=self.root.as_uri(),
                workspaceFolders=self.folders,
                clientInfo=dict(name="StupidJ", version="0.2"),
                capabilities=dict(
                    window=dict(workDoneProgress=True),
                    workspace=dict(
                        workspaceFolders=True,
                        didChangeWatchedFiles=dict(dynamicRegistration=self.batch),
                    ),
                    textDocument=dict(
                        definition=dict(linkSupport=True),
                        synchronization=dict(didSave=True),
                    ),
                ),
            ),
            120,
        )
        self.send(method="initialized", params={})
        self.startup_deadline = time.monotonic() + 12

    def definition(self, params):
        # Cached projects can answer before Gradle finishes. Only retry empty
        # startup responses, and make one final request when ready arrives.
        delay = 0.08
        while True:
            settled = self.ready.is_set()
            result = self.request("textDocument/definition", params)
            remaining = self.startup_deadline - time.monotonic()
            if result or not self.batch or settled or remaining <= 0:
                return result
            self.ready.wait(min(delay, remaining))
            delay = min(delay * 2, 0.5)

    def update(self, name, text):
        uri = (self.root / name).as_uri()
        version = self.versions.get(name, 0) + 1
        self.versions[name] = version
        doc = dict(uri=uri, version=version)
        if version == 1:
            doc.update(
                languageId="java" if name.endswith(".java") else "kotlin", text=text
            )
            self.send(method="textDocument/didOpen", params=dict(textDocument=doc))
        else:
            self.send(
                method="textDocument/didChange",
                params=dict(textDocument=doc, contentChanges=[dict(text=text)]),
            )

    def notify_files(self, changed, previous, current):
        events = []
        for name in sorted(changed):
            if not name.endswith(SOURCE):
                continue
            uri = (self.root / name).as_uri()
            # kotlin-analyzer ignores disk events for open document overlays.
            if self.versions.pop(name, None) is not None:
                self.send(method="textDocument/didClose",
                          params=dict(textDocument=dict(uri=uri)))
            kind = 3 if name not in current else 2 if name in previous else 1
            events.append(dict(uri=uri, type=kind))
        if events:
            self.send(method="workspace/didChangeWatchedFiles", params=dict(changes=events))

    def close(self):
        if self.proc.poll() is None:
            try:
                self.request("shutdown", None, 2)
                self.send(method="exit", params={})
                self.proc.wait(2)
            except Exception:
                if self.proc.poll() is None:
                    self.proc.terminate()
                    try:
                        self.proc.wait(3)
                    except subprocess.TimeoutExpired:
                        self.proc.kill()
                        self.proc.wait()
        self.proc.stdin.close()
        self.proc.stdout.close()


class Scratch:
    """Reuse a repository URI for IDE caches without retaining the working copy."""

    def __init__(self, common):
        cache = Path.home() / "Library/Caches/StupidJ/lsp"
        cache.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.name = cache / hashlib.sha256(bytes(common)).hexdigest()
        self.lock = self.name.with_suffix(".lock").open("a")
        try:
            fcntl.flock(self.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            self.lock.close()
            raise RuntimeError(
                "Kotlin LSP already active in another StupidJ window"
            )
        # Never delete a directory from an interrupted previous run.
        if self.name.exists():
            self.name = Path(tempfile.mkdtemp(dir=cache))
        else:
            self.name.mkdir(mode=0o700)

    def cleanup(self):
        try:
            shutil.rmtree(self.name)
        finally:
            self.lock.close()


def native_tool():
    here = Path(__file__).resolve().parent
    tool = here / "nano-mirror"
    if here.name == "Sources":
        tool = here.parent / ".build" / "nano-mirror"
    return tool if os.access(tool, os.X_OK) else None


class Watch:
    def __init__(self, tool, root):
        self.root = root
        self.proc = subprocess.Popen(
            [tool, "watch", root],
            bufsize=0,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        )

    def clean(self):
        self.proc.stdin.write(b"check\n")
        self.proc.stdin.flush()
        if not select.select([self.proc.stdout], [], [], 1)[0]:
            raise TimeoutError("Mirror watcher timed out")
        reply = self.proc.stdout.readline()
        if reply not in (b"clean\n", b"dirty\n"):
            raise OSError("Mirror watcher unavailable")
        return reply == b"clean\n"

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait()
        self.proc.stdin.close()
        self.proc.stdout.close()


class Mirror:
    def __init__(self, lab, server_class=Server):
        self.lab = lab
        self.factory = server_class
        self.tool = native_tool()
        self.skip_watch = None
        self.watch = None
        self.valid = False
        self.server = None
        self.temp = None
        self.repo = None
        self.files = {}
        self.index_key = None
        self.tracked = {}

    def stop_watch(self):
        if self.watch:
            self.watch.close()
            self.watch = None
        self.valid = False

    def close(self):
        self.stop_watch()
        if self.server:
            self.server.close()
        self.server = None
        if self.temp:
            self.temp.cleanup()
        self.temp = None
        self.files = {}
        self.index_key = None
        self.tracked = {}

    def sync(self, root, timer=None):
        timer = timer or Timings()
        key = index_key(root)
        reuse = key is not None and key == self.index_key
        if self.watch and self.watch.root != root:
            self.stop_watch()
        if self.tool and reuse and self.skip_watch != root:
            try:
                if not self.watch:
                    self.stop_watch()
                    self.watch = Watch(self.tool, root)
                clean = self.watch.clean()
                timer.mark("watch")
                if clean and reuse and self.valid:
                    return 0
            except OSError:
                self.stop_watch()
                self.skip_watch = root
        self.valid = False
        if not reuse:
            common = (
                root / git(root, "rev-parse", "--git-common-dir").strip()
            ).resolve()
            if self.repo and self.repo != common:
                raise ValueError("Different repository · restart Kotlin LSP")
            self.repo = common
        timer.mark("repo")
        if not reuse:
            self.tracked = tracked(root, timer)
            self.index_key = key
        current = snapshot(root, timer, self.tracked)
        if key is not None and index_key(root) != key:
            # Git status may refresh the index. Reconcile with the new version.
            self.index_key = None
            current = snapshot(root, timer, tracked(root, timer))
        changed = (
            set()
            if current is self.files
            else {
                n
                for n in self.files.keys() | current.keys()
                if self.files.get(n) != current.get(n)
            }
        )
        if self.server and any(
            n.endswith(BUILD) or n.startswith(("buildSrc/", "build-logic/", "gradle/"))
            for n in changed
        ):
            self.close()
            raise ValueError("Build configuration changed · restart Kotlin LSP")
        if not self.server:
            self.temp = Scratch(self.repo)
            self.root = Path(self.temp.name).resolve() / self.repo.parent.name
            self.root.mkdir()
            changed = set(current)
        timer.mark("diff")
        pipe_start = getattr(self.server, "pipe_ms", 0)
        batch = getattr(self.server, "batch", False)
        # Open previous text first so the server can invalidate its existing PSI.
        if self.server and not batch:
            for name in changed:
                if (
                    name.endswith(SOURCE)
                    and name in self.files
                    and name not in self.server.versions
                ):
                    self.server.update(name, regular(self.root, name).read_text())
        timer.mark("open")
        for name in changed - current.keys():
            regular(self.root, name).unlink(missing_ok=True)
        copies = changed & current.keys()
        if self.tool and not self.server and len(copies) >= 64:
            subprocess.run(
                [self.tool, "copy", root, self.root],
                input="\0".join(sorted(copies)).encode(),
                check=True,
            )
        else:
            for name in copies:
                dest = regular(self.root, name)
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(regular(root, name), dest)
        timer.mark("copy")
        if batch:
            self.server.notify_files(changed, self.files, current)
        elif self.server:
            for name in changed:
                if name.endswith(SOURCE):
                    self.server.update(
                        name, (self.root / name).read_text() if name in current else ""
                    )
        else:
            self.server = self.factory(self.root, self.lab)
            self.server.initialize()
        timer.mark("notify" if self.files else "initialize")
        if self.files:
            timer.ms["pipe_subset"] = getattr(self.server, "pipe_ms", 0) - pipe_start
        self.files = current
        self.valid = True
        return len(changed)

    def handle(self, item, timer=None):
        timer = timer or Timings()
        root = Path(item["root"]).resolve()
        start = time.monotonic()
        count = self.sync(root, timer)
        server = self.server
        hits = []
        if "path" in item:
            name = item["path"]
            if name not in self.files:
                raise ValueError("Source is not in the analysis project")
            path = regular(self.root, name)
            body = path.read_bytes()
            if (
                body != item["text"].encode()
                or body != regular(root, name).read_bytes()
            ):
                raise ValueError("Source changed · refresh before navigation")
            if name not in server.versions:
                server.update(name, path.read_text())
            if server.failure:
                raise RuntimeError(server.failure)
            params = dict(
                textDocument=dict(uri=path.as_uri()), position=item["position"]
            )
            timer.mark("source")
            result = server.definition(params)
            if server.failure:
                raise RuntimeError(server.failure)
            timer.mark("definition")
            for target in (
                result if isinstance(result, list) else [result] if result else []
            ):
                url = urlparse(target.get("uri") or target["targetUri"])
                dest = Path(unquote(url.path)).resolve()
                if url.scheme != "file" or not dest.is_relative_to(self.root):
                    continue
                rel = dest.relative_to(self.root).as_posix()
                if rel not in self.files:
                    continue
                body = dest.read_bytes()
                if body != regular(root, rel).read_bytes():
                    continue
                pos = (target.get("targetSelectionRange") or target["range"])["start"]
                lines = body.decode().splitlines()
                row = pos["line"]
                if row >= len(lines):
                    continue
                hits.append(
                    dict(
                        path=rel,
                        line=row + 1,
                        title=lines[row].strip()[:180],
                        column=pos["character"],
                        digest=hashlib.sha256(body).hexdigest(),
                    )
                )
        timer.mark("verify")
        timer.ms["total"] = (timer.last - timer.start) * 1000
        label = server.backend
        if server.partial:
            label += " · partial build model"
        return dict(
            hits=hits,
            message=f"{label} · {count} synced · {round((time.monotonic() - start) * 1000)} ms",
        )


def main():
    mirror = Mirror(Path(sys.argv[1]).resolve())

    def stop(*_):
        raise SystemExit

    signal.signal(signal.SIGTERM, stop)
    try:
        for line in sys.stdin:
            try:
                reply = mirror.handle(json.loads(line))
            except Exception as exc:
                mirror.close()
                reply = dict(error=str(exc))
            print(json.dumps(reply), flush=True)
    finally:
        mirror.close()


if __name__ == "__main__":
    main()
