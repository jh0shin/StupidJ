import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from Sources.engine import git, local_diff, markers, run


class Repository(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, Path.cwd())
        env = patch.dict(os.environ, HOME=tmp.name, GIT_CONFIG_NOSYSTEM="1")
        env.start()
        self.addCleanup(env.stop)
        self.root = Path(tmp.name).resolve() / "primary"
        self.root.mkdir()
        os.chdir(self.root)
        git("init", "-q", "-b", "main")
        git("config","user.name","Nano test")
        git("config","user.email","nano@example.invalid")
        self.file = Path("테스트 service.kt")
        self.file.write_text("package other\nclass Service {\n fun find() = 1\n}\n")
        Path("Api.kt").write_text("package app\nimport other.Service\nclass Api(val svc: Service)\n")
        git("add",".")
        git("commit","-qm","base")

    def test_markers_use_head_and_live_buffer(self):
        path = str(self.file)
        base = self.file.read_bytes()
        edited = base.replace(b"= 1", b"= 2")
        self.file.write_bytes(edited)
        git("add", path)
        self.assertEqual(markers(path, edited), [[3, 1]])
        self.assertEqual(markers(path, edited + b"// extra\n"), [[3, 1], [5, 1]])
        self.assertEqual(markers(path, base), [])
        self.assertEqual(markers(path, base.split(b"\n", 1)[1]), [[0, 0]])
        self.assertEqual(markers("new.kt", b"a\nb\n"), [[1, 2]])
        git("commit", "-qm", "edited")
        self.assertEqual(markers(path, edited), [])

    def test_local_split_diff(self):
        path = str(self.file)
        draft = self.file.read_bytes().replace(b"= 1", b"= 3")
        rows = local_diff(path, draft)["lines"]
        self.assertEqual(rows[2]["a"], ["3", " fun find() = 1"])
        self.assertEqual(rows[2]["b"], ["3", " fun find() = 3"])
        self.assertEqual(local_diff(path)["message"], "Identical contents")
        self.file.unlink()
        self.assertIsNone(local_diff(path)["lines"][0]["b"])
        self.assertIsNone(local_diff("new.kt", b"class A")["lines"][0]["a"])

    def selected(self, paths, **options):
        payload = json.dumps(dict(dict(paths=paths, message="selected", amend=False, push=False), **options))
        review = run("commit-selected", payload)
        return run("commit-selected", payload, review["token"])

    def test_selected_preserves_other_index(self):
        Path("Api.kt").write_text("staged")
        git("add", "Api.kt")
        self.file.unlink()
        Path("new file.kt").write_text("new")
        self.selected([str(self.file), "new file.kt"])
        self.assertEqual(git("diff", "--cached", "--name-only").strip(), "Api.kt")
        self.assertEqual(git("show", ":Api.kt"), "staged")
        self.assertEqual(git("show", "HEAD:new file.kt"), "new")
        self.assertNotIn(str(self.file), git("ls-files", "-z"))
        self.selected(["Api.kt"], amend=True, message="amended")
        self.assertEqual(git("rev-list", "--count", "HEAD").strip(), "2")
        self.assertEqual(run("last-message")["message"], "amended")

    def test_selected_stale_or_partial(self):
        self.file.write_text("edit")
        payload = json.dumps(dict(paths=[str(self.file)], message="x", amend=False, push=False))
        token = run("commit-selected", payload)["token"]
        self.file.write_text("changed")
        with self.assertRaisesRegex(ValueError, "review again"):
            run("commit-selected", payload, token)
        git("add", str(self.file))
        self.file.write_text("partial")
        with self.assertRaisesRegex(ValueError, "Partially staged"):
            run("commit-selected", payload)
        self.assertEqual(git("show", ":"+str(self.file)), "changed")

    def test_selected_push_local(self):
        remote = str(self.root.parent / "upstream.git")
        git("init", "--bare", remote)
        git("remote", "add", "origin", remote)
        git("push", "-u", "origin", "main")
        self.file.write_text("edit")
        result = self.selected([str(self.file)], push=True)
        self.assertIn("pushed", result["message"])
        self.assertEqual(git("rev-parse", "HEAD"), git("--git-dir="+remote, "rev-parse", "main"))

    def test_history(self):
        root = run("history", "", "1")["commits"][0]["id"]
        self.assertFalse(run("commit-files", root)["parent"])
        git("mv", str(self.file), "new name.kt")
        Path("photo").write_bytes(b"\0data")
        git("add", ".")
        git("commit", "-qm", "rename")
        history = run("history", "refs/heads/main", "1")
        self.assertTrue(history["more"])
        result = run("commit-files", history["commits"][0]["id"])
        self.assertEqual(root, result["parent"])
        rename, photo = result["changeset"]
        self.assertEqual(rename["previous"], str(self.file))
        self.assertEqual(rename["kind"], "R")
        self.assertEqual(run("revision-diff", photo["old"], photo["new"])["message"], "Binary file")

    def test_revision_diff(self):
        self.file.write_text(self.file.read_text().replace("= 1", "= 2"))
        git("commit", "-qam", "edit")
        change = run("commit-files", git("rev-parse", "HEAD").strip())["changeset"][0]
        self.file.write_text("uncommitted")
        rows = run("revision-diff", change["old"], change["new"])["lines"]
        self.assertEqual(rows[2]["a"], ["3", " fun find() = 1"])
        self.assertEqual(rows[2]["b"], ["3", " fun find() = 2"])
        self.assertEqual(self.file.read_text(), "uncommitted")

    def apply(self, op, path="", value=""):
        token = run("git", op, path, value)["token"]
        return run("git", op, path, value, token)

    def test_navigation_keywords(self):
        source = "import a.B\nprivate data class Foo(val data: String)\nfun `class`() = 1\n"
        Path("Keywords.kts").write_text(source)
        for word in ("import", "private", "data", "class", "val", "fun"):
            with self.subTest(word=word):
                self.assertTrue(run("usages", "Keywords.kts", word,
                                    str(source.index(word)))["skipNavigation"])
        self.assertEqual(run("usages", "Keywords.kts", "data", str(source.rindex("data"))), {"hits": []})
        self.assertEqual(run("usages", "Keywords.kts", "class", str(source.rindex("class"))), {"hits": []})
        for word in ("String", "B"):
            self.assertEqual(run("usages", "Keywords.kts", word, str(source.rindex(word))), {})

    def test_class_variable_scope(self):
        source = """class A(val count: Int) {
    private val total = count
    fun read() = total + count
    fun shadow(total: Int) = total + this.total
    fun local() {
        val total = 1
        println(total)
    }
    fun other(b: B) = b.total
    class Nested {
        val total = 1
    }
}
class B(val total: Int)
"""
        self.file.write_text(source)
        Path("Other.kt").write_text("val total = 2")
        with patch("Sources.engine.git", side_effect=AssertionError("project search")):
            for word, start, expected in [
                    ("count", source.index("count"), [2, 3]),
                    ("total", source.index("total"), [3, 4]),
                    ("total", source.index("total = 1"), [7]),
                    ("total", source.rindex("total"), [])]:
                hits = run("usages", str(self.file), word, str(start))["hits"]
                self.assertEqual([h["line"] for h in hits], expected)

    def test_function_usages(self):
        source = """class Service {
    private fun find() = 1
    fun use() = this.find()
    val callback = ::find
    val bound = this::find
    val find = "find()" // find()
}
class Other {
    fun find() = find()
}
"""
        self.file.write_text(source)
        Path("Other.kt").write_text("fun use() = find()")
        hits = run("usages", str(self.file), "find", str(source.index("find")))["hits"]
        self.assertEqual([(h["path"], h["line"]) for h in hits],
                         [(str(self.file), i) for i in (3, 4, 5)])
        self.assertEqual(run("usages", str(self.file), "find", str(source.index("find", 40))), {})
        self.file.write_text("private fun find() = 1\nfun test() = find()")
        self.assertEqual(len(run("usages", str(self.file), "find", "12")["hits"]), 1)
        self.file.write_text("fun find() = 1")
        self.assertEqual(run("usages", str(self.file), "find", "4")["hits"][0]["path"], "Other.kt")

    def test_usages(self):
        hits = run("usages", str(self.file), "Service", "20")["hits"]
        self.assertEqual([h["line"] for h in hits], [2, 3])
        self.assertEqual(run("usages", "Api.kt", "Service", "25"), {})
        source = 'enum class Color { RED, BLUE }\nval a = Color.RED // RED\nval b = "RED"\n'
        Path("Colors.kt").write_text(source)
        for name, col in [("Color", 8), ("RED", 14)]:
            hits = run("usages", "Colors.kt", name, str(source.index(name)))["hits"]
            self.assertEqual([(h["line"], h["column"]) for h in hits], [(2, col)])
        self.assertEqual(run("usages", "Colors.kt", "BLUE", str(source.index("BLUE")))["hits"], [])

    def test_changes(self):
        self.file.write_text("val edited = 1\n")
        self.assertIn("+val edited", run("diff", "", str(self.file))["message"])
        self.apply("Stage",str(self.file))
        self.apply("Unstage",str(self.file))
        self.assertEqual(run("inventory")["changes"][str(self.file)], " M")
        self.apply("Stage",str(self.file))
        self.apply("Commit",value="test commit")
        self.apply("Revert HEAD")
        self.assertIn("fun find",self.file.read_text())
        self.apply("Rename branch",value="새브랜치")
        self.assertEqual(run("inventory")["trees"][0]["title"],"새브랜치")
        self.apply("Rename file", str(self.file),"next.kt")
        self.assertTrue(Path("next.kt").exists())

    def test_stale(self):
        self.file.write_text("one")
        token = run("git","Stage",str(self.file),"")["token"]
        self.file.write_text("two")
        with self.assertRaises(ValueError):
            run("git","Stage",str(self.file),"",token)

    def test_worktrees(self):
        lookup = lambda: run("lookup","Api.kt","find","svc")
        self.assertEqual(lookup()["hits"][0]["line"],3)
        git("worktree","add","-qb","other","../secondary")
        os.chdir("../secondary")
        self.assertTrue(lookup()["message"].startswith("0 parsed"))
        self.file.write_text("class Changed\n")
        self.assertFalse(lookup()["hits"])
        self.assertEqual(run("search","Changed")["hits"][0]["path"],str(self.file))
        self.file.unlink()
        self.assertFalse(lookup()["hits"])
        os.chdir(self.root)
        self.assertEqual(lookup()["hits"][0]["line"],3)
        self.assertEqual(len(run("inventory")["trees"]),2)

    def test_overload(self):
        self.file.write_text("package other\nclass Service {\n fun find() = 1\n fun find(i:Int)=i\n private fun find(d:Double)=d\n}\n")
        Path("Other.kt").write_text("package third\nclass Other {\n fun find() = 2\n}\n")
        hits = run("lookup","Api.kt","find","svc")["hits"]
        self.assertEqual([h["line"] for h in hits],[3,4])
