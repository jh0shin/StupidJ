"""No JVM required. Verify the real mirror and Git with a recording LSP transport."""

from pathlib import Path
import os
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from Sources.semantic import Mirror, Server, native_tool, regular


class RecordingServer:
    backend = "test"
    partial = False

    def __init__(self, root, lab):
        self.root = root
        self.versions = {}
        self.text = {}
        self.failure = None
        self.closed = False
        self.results = []

    def initialize(self):
        pass

    def update(self, name, text):
        self.text[name] = text
        self.versions[name] = self.versions.get(name, 0) + 1

    def definition(self, params):
        return self.results

    def close(self):
        self.closed = True


class MirrorTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        parent = Path(tmp.name).resolve()
        environ = patch.dict(os.environ, HOME=str(parent), GIT_CONFIG_NOSYSTEM="1")
        environ.start()
        self.addCleanup(environ.stop)
        self.repo = parent / "원본 repo"
        self.repo.mkdir()
        self.alt = parent / "alt"
        self.git("init", "-qb", "main")
        (self.repo / "A.kt").write_text("fun a() = service.foo()\n")
        (self.repo / "B.kt").write_text("fun foo() = 1\n")
        self.git("add", ".")
        self.git(
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.invalid",
            "commit",
            "-qm",
            "test",
        )
        self.git("worktree", "add", "-q", "--detach", str(self.alt))
        self.mirror = Mirror(parent, RecordingServer)
        self.addCleanup(self.mirror.close)
        self.mirror.sync(self.repo)
        self.server = self.mirror.server

    def git(self, *args):
        subprocess.run(["git", "-C", self.repo, *args], check=True)

    def test_batch_closes_changed_buffers_and_sends_one_disk_event(self):
        events = []
        server = self.server
        server.batch = True
        server.notify_files = Server.notify_files.__get__(server)
        server.send = lambda **msg: events.append(msg)
        server.versions.update({"A.kt": 1, "B.kt": 2})
        (self.alt / "B.kt").write_text("fun foo() = 2")
        (self.alt / "추가.java").write_text("class Extra {}")
        self.mirror.sync(self.alt)
        self.assertEqual(server.versions, {"A.kt": 1})
        self.assertEqual([m["method"] for m in events], [
            "textDocument/didClose", "workspace/didChangeWatchedFiles"
        ])
        self.assertEqual(events[-1]["params"]["changes"], [
            dict(uri=(self.mirror.root / "B.kt").as_uri(), type=2),
            dict(uri=(self.mirror.root / "추가.java").as_uri(), type=1),
        ])
        self.mirror.sync(self.repo)
        self.assertEqual(events[-1]["params"]["changes"][1]["type"], 3)
        self.mirror.sync(self.repo)
        self.assertEqual(len(events), 3)

    def test_overlay_and_restore(self):
        target = self.alt / "B.kt"
        target.write_text("fun foo() = 2\n")
        (self.alt / "추가.kt").write_text("class Extra")
        self.assertEqual(self.mirror.sync(self.alt), 2)
        self.assertEqual(self.server.text["B.kt"], target.read_text())
        self.assertEqual(self.server.text["추가.kt"], "class Extra")
        target.unlink()
        self.mirror.sync(self.alt)
        self.assertEqual(self.server.text["B.kt"], "")
        self.mirror.sync(self.repo)
        self.assertIs(self.server, self.mirror.server)
        self.assertEqual(self.server.text["B.kt"], "fun foo() = 1\n")
        self.assertEqual(self.server.text["추가.kt"], "")
        self.assertFalse((self.mirror.root / "추가.kt").exists())
        self.assertFalse(target.exists())
        self.assertEqual(self.mirror.sync(self.repo), 0)

    def test_immediate_edits(self):
        target = self.repo / "B.kt"
        for i in range(10):
            target.write_text(f"fun foo() = {i + 2}\n")
            self.assertEqual(self.mirror.sync(self.repo), 1)
            self.assertEqual(self.server.text["B.kt"], target.read_text())
        added = self.repo / "new.kt"
        added.write_text("class Added")
        self.assertEqual(self.mirror.sync(self.repo), 1)
        added.unlink()
        self.assertEqual(self.mirror.sync(self.repo), 1)
        self.assertEqual(self.server.text["new.kt"], "")
        self.git("restore", "B.kt")
        self.assertEqual(self.mirror.sync(self.repo), 1)

    @unittest.skipUnless(native_tool(), "Build nano-mirror first")
    def test_watcher_exit_and_fallback(self):
        self.mirror.sync(self.repo)
        with patch("Sources.semantic.git", side_effect=AssertionError):
            self.assertEqual(self.mirror.sync(self.repo), 0)
        self.mirror.watch.proc.kill()
        self.mirror.watch.proc.wait()
        (self.repo / "B.kt").write_text("fun foo() = 5")
        self.assertEqual(self.mirror.sync(self.repo), 1)
        self.assertIsNone(self.mirror.watch)
        self.mirror.tool = None
        (self.repo / "B.kt").write_text("fun foo() = 6")
        self.assertEqual(self.mirror.sync(self.repo), 1)

    @unittest.skipUnless(native_tool(), "Build nano-mirror first")
    def test_bulk_copy(self):
        self.mirror.close()
        for i in range(70):
            (self.repo / f"파일 {i}.kt").write_text(str(i))
        self.assertEqual(self.mirror.sync(self.repo), 72)
        for i in range(70):
            self.assertEqual((self.mirror.root / f"파일 {i}.kt").read_text(), str(i))
        target = self.repo / "파일 1.kt"
        target.write_text("changed")
        self.assertEqual((self.mirror.root / target.name).read_text(), "1")

    def test_same_tree_build_change(self):
        (self.repo / "settings.gradle.kts").write_text("include()")
        with self.assertRaisesRegex(ValueError, "Build configuration changed"):
            self.mirror.sync(self.repo)

    def test_mapping(self):
        span = dict(start=dict(line=0, character=4))
        self.server.results = [
            dict(
                targetUri=(self.mirror.root / "B.kt").as_uri(),
                targetSelectionRange=span,
            ),
            dict(uri=(self.alt / "B.kt").as_uri(), range=span),
            dict(uri="jar:file:///outside", range=span),
            dict(
                uri=(self.mirror.root / "B.kt").as_uri(),
                range=dict(start=dict(line=42, character=0)),
            ),
        ]
        item = dict(
            root=str(self.repo),
            path="A.kt",
            text=(self.repo / "A.kt").read_text(),
            position=dict(line=0, character=18),
        )
        hits = self.mirror.handle(item)["hits"]
        self.assertEqual(
            [(h["path"], h["line"], h["column"]) for h in hits], [("B.kt", 1, 4)]
        )
        self.assertEqual(len(hits[0]["digest"]), 64)
        item["text"] = "outdated"
        with self.assertRaisesRegex(ValueError, "Source changed"):
            self.mirror.handle(item)

    def test_build_change_stops_server(self):
        path = self.mirror.root
        (self.alt / "settings.gradle.kts").write_text('rootProject.name = "other"')
        with self.assertRaisesRegex(ValueError, "Build configuration changed"):
            self.mirror.sync(self.alt)
        self.assertTrue(self.server.closed)
        self.assertFalse(path.exists())

    def test_lock_and_paths(self):
        other = Mirror(self.alt, RecordingServer)
        self.addCleanup(other.close)
        with self.assertRaisesRegex(RuntimeError, "already active"):
            other.sync(self.alt)
        (self.repo / "link.kt").symlink_to(self.alt / "A.kt")
        for name in ("link.kt", "../alt/A.kt"):
            with self.assertRaises(ValueError):
                regular(self.repo, name)
