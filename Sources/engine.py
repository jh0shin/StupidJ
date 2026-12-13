"""Local repository queries. stdout is a single JSON response."""
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time


def git(*args, ok=(0,), env=None):
    proc = subprocess.run(["git", "--literal-pathspecs", *args], capture_output=True, env=env)
    if proc.returncode not in ok:
        raise ValueError((proc.stderr or proc.stdout).decode(errors="replace"))
    return proc.stdout.decode(errors="replace")


def tree_list():
    result = []
    for record in git("worktree", "list", "--porcelain", "-z").split("\0\0"):
        if record:
            fields = dict(line.partition(" ")[::2] for line in record.split("\0"))
            if "bare" not in fields and "prunable" not in fields:
                result.append(dict(path=fields["worktree"], title=fields.get(
                    "branch", fields["HEAD"][:8]).removeprefix("refs/heads/")))
    return result


def status():
    raw = git("status", "--porcelain=v1", "-z", "--no-renames", "-uall")
    return {row[3:]: row[:2] for row in raw.split("\0") if row}


def inventory():
    changes = status()
    files = sorted(set(git("ls-files", "-z", "-co", "--exclude-standard").split("\0")) - {""})
    files = [f for f in files if changes.get(f, "  ")[1] != "D"]
    return dict(trees=tree_list(), files=files, changes=changes,
                branches=git("for-each-ref", "--format=%(refname:short)", "refs/heads",
                             "refs/remotes").splitlines())


def declarations(parser, query, data):
    tree = parser.parse(data)
    caps = query.captures(tree.root_node)
    package = next(iter(caps.get("pkg", [])), None)
    pkg = package.text.decode() if package else ""
    for node in caps.get("id", []):
        decl = node.parent
        if decl.type == "variable_declaration":
            decl = decl.parent
        owner = ""
        if decl.parent and decl.parent.type == "class_body":
            cls = decl.parent.parent.child_by_field_name("name")
            if cls:
                owner = cls.text.decode()
        if decl.type == "class_parameter":
            if not re.search(rb"\b(val|var)\b", decl.text):
                continue
            ancestor = decl.parent
            while ancestor and ancestor.type != "class_declaration":
                ancestor = ancestor.parent
            cls = ancestor and ancestor.child_by_field_name("name")
            if cls:
                owner = cls.text.decode()
        elif decl.parent and decl.parent.type not in ("source_file", "class_body", "enum_class_body"):
            continue
        private = any(c.type == "modifiers" and b"private" in c.text.split() for c in decl.children)
        params = next((c for c in decl.children if c.type == "function_value_parameters"), None)
        signature = " ".join(params.text.decode().split())[:250] if params else ""
        yield (node.text.decode(), pkg, owner, node.start_point.row + 1, private, signature)


def index(db):
    import tree_sitter as ts
    import tree_sitter_kotlin as kt
    lang = ts.Language(kt.language())
    parser = ts.Parser(lang)
    query = lang.query("""
    (package_header (qualified_identifier) @pkg)
    (class_declaration name: (identifier) @id)
    (object_declaration name: (identifier) @id)
    (function_declaration name: (identifier) @id)
    (property_declaration (variable_declaration (identifier) @id))
    (class_parameter (identifier) @id)
    """)
    db.executescript("""
    create table if not exists blobs(id text primary key);
    create table if not exists symbols(id text,name text,pkg text,owner text,line integer,private integer,signature text);
    create index if not exists by_name on symbols(name);
    create temp table files(path text primary key,id text);
    create index by_blob on files(id);
    """)
    changes = status()
    entries = {}
    for row in git("ls-files", "-s", "-z").split("\0"):
        if row.endswith((".kt", ".kts")):
            meta, path = row.split("\t", 1)
            mode, oid, stage = meta.split()
            if mode.startswith("100") and stage == "0":
                entries[path] = oid
    known = {r[0] for r in db.execute("select id from blobs")}
    count = 0
    for path in changes:
        if path.endswith((".kt", ".kts")):
            entries[path] = None
    with db:
        for path, oid in entries.items():
            data = None
            if path in changes or oid not in known:
                file = Path(path)
                if not file.is_file() or file.is_symlink() or file.stat().st_size > 4_000_000:
                    continue
                data = file.read_bytes()
                digest = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
                if oid != digest:
                    oid = digest
            if oid not in known:
                db.executemany("insert into symbols values(?,?,?,?,?,?,?)",
                               [(oid, *row) for row in declarations(parser, query, data)])
                db.execute("insert into blobs values(?)", (oid,))
                known.add(oid)
                count += 1
            db.execute("insert into files values(?,?)", (path, oid))
    return count


def lookup(db, path, name, receiver):
    text = Path(path).read_text()
    imports = {alias or fq.split(".")[-1]: fq for fq, alias in re.findall(
        r"(?m)^import ([\w.]+)(?: as (\w+))?", text)}
    types = set(re.findall(r"\b" + re.escape(receiver) + r"\s*:\s*([\w.]+)", text)) if receiver else set()
    typ = next(iter(types)) if len(types) == 1 else receiver
    target = imports.get(typ, typ)
    if not receiver and name in imports:
        name = imports[name].split(".")[-1]
    rows = db.execute("""select path,pkg,owner,line,private,signature from symbols
                         join files using(id) where name=?""", (name,))
    hits = []
    for file, pkg, owner, line, private, signature in rows:
        if private and file != path:
            continue
        fq = ".".join(filter(None, [pkg, owner]))
        exact = (receiver and owner and fq == target) or (
            not receiver and fq + "." + name in imports.values())
        rank = 0 if exact else 1 if file == path or (owner and owner == typ) else 2
        hits.append((rank, file, line, ".".join(filter(None, [owner, name])) + signature))
    hits.sort()
    if hits and hits[0][0] == 0:
        hits = [h for h in hits if h[0] == 0]
    return [dict(path=f, line=i, title=t) for _, f, i, t in hits[:200]]


def state():
    head = git("rev-parse", "--verify", "HEAD", ok=(0, 128)).strip()
    branch = git("symbolic-ref", "--short", "-q", "HEAD", ok=(0, 1)).strip()
    return branch, head


OPERATION_MARKERS = ("MERGE_HEAD", "REVERT_HEAD", "CHERRY_PICK_HEAD", "rebase-merge", "rebase-apply", "sequencer")


def commit_selected(payload, token=""):
    import tempfile
    options = json.loads(payload)
    paths = sorted(set(options["paths"]))
    message = options["message"].strip()
    amend, push = options["amend"], options["push"]
    branch, head = state()
    if not branch:
        raise ValueError("Switch to a local branch before committing")
    if not message or not paths or (amend and not head):
        raise ValueError("Select changes and enter a message")
    changes = status()
    if any(path not in changes or (Path(path).is_dir() and not Path(path).is_symlink()) for path in paths):
        raise ValueError("Files changed or unsupported directory · refresh changes")
    if any(changes[path] != "??" and " " not in changes[path] for path in paths):
        raise ValueError("Partially staged files · stage or unstage them first")
    if git("ls-files", "-u") or any(Path(git("rev-parse", "--git-path", name).strip()).exists()
                                   for name in OPERATION_MARKERS):
        raise ValueError("Finish the current Git operation first")
    remote = target = ""
    if push:
        remote = git("config", "--get", f"branch.{branch}.remote", ok=(0,1)).strip()
        target = git("config", "--get", f"branch.{branch}.merge", ok=(0,1)).strip()
        if not remote or remote == "." or not target.startswith("refs/heads/"):
            raise ValueError("Configure an upstream branch before pushing")
    with tempfile.TemporaryDirectory() as folder:
        env = dict(os.environ, GIT_INDEX_FILE=os.path.join(folder, "index"))
        def isolated(*args):
            return git(*args, env=env)
        isolated("read-tree", head or "--empty")
        isolated("add", "-A", "--", *paths)
        tree = isolated("write-tree").strip()
        patch = isolated("diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-color")
        if not patch:
            raise ValueError("No changes against HEAD")
        summary = f"{branch} · {head[:10]} · {'Amend' if amend else 'Commit'}\n"
        if push:
            summary += f"Push → {remote} / {target}\n"
        summary += f"{message}\n\n" + patch
        index = git("ls-files", "-s", "-z", "--", *paths)
        digest = hashlib.sha256(json.dumps([payload, head, summary, tree, index]).encode()).hexdigest()
        if not token:
            return dict(token=digest, message=summary)
        if digest != token:
            raise ValueError("Repository changed · review again")
        isolated("commit", *(["--amend"] if amend else []), "-m", message)
        oid = state()[1]
        result = f"Committed {oid[:10]}"
        if git("ls-files", "-s", "-z", "--", *paths) != index:
            return dict(message=f"{result} · index refresh failed: staging changed during commit")
        try:
            git("reset", "-q", oid, "--", *paths)
        except ValueError as error:
            return dict(message=f"{result} · index refresh failed: {error}")
        if push:
            try:
                git("push", "--", remote, oid + ":" + target,
                    env=dict(os.environ, GIT_TERMINAL_PROMPT="0"))
                result += " · pushed"
            except ValueError as error:
                result += f" · push failed: {error}"
        return dict(message=result)


def plan(operation, path, value):
    branch, head = state()
    if not branch:
        raise ValueError("Detached HEAD · switch to a local branch first")
    if any(Path(git("rev-parse", "--git-path", name).strip()).exists()
           for name in OPERATION_MARKERS):
        raise ValueError("Finish the current Git operation first")
    changes = status()
    if any(s in ("DD","AU","UD","UA","DU","AA","UU") for s in changes.values()):
        raise ValueError("Resolve conflicts first")
    opts = ["--no-ext-diff", "--no-textconv", "--no-color"]
    summary = f"{branch} · {head[:10]}\n"
    if operation in ("Stage", "Unstage", "Rename file"):
        file = Path(path)
        if not path or file.is_absolute() or ".." in file.parts or file.is_symlink():
            raise ValueError("Invalid file path")
        summary += path + "\n"
        if file.is_file():
            summary += hashlib.sha256(file.read_bytes()).hexdigest()[:12] + "\n"
        summary += git("diff", *opts, "--cached", "--", path) + git("diff", *opts, "--", path)
        if operation == "Stage":
            cmd = ["add", "--", path]
        elif operation == "Unstage":
            cmd = ["restore", "--staged", "--", path] if head else ["rm","--cached","--",path]
        else:
            if not value or value in (".","..",".git") or "/" in value:
                raise ValueError("Enter a new filename without a path")
            dest = file.with_name(value)
            if dest.exists() or dest.is_symlink() or not file.is_file():
                raise ValueError("Destination exists or source missing")
            cmd = ["mv", "--", path, str(dest)]
            summary += f"\n→ {dest} (staged, no reference updates)"
    elif operation == "Commit":
        if not value.strip():
            raise ValueError("Enter a commit message")
        staged = git("diff", *opts, "--cached")
        if not staged:
            raise ValueError("Nothing staged")
        summary += value + "\n" + staged
        cmd = ["commit", "-m", value]
    elif operation == "Rename branch":
        git("check-ref-format", "--branch", value)
        if not value or value.startswith(("-", "@{")):
            raise ValueError("Invalid branch name")
        summary += "→ " + value
        cmd = ["branch", "-m", branch, value]
    elif operation == "Revert HEAD":
        if changes or not head or len(git("rev-list","--parents","-1",head).split()) != 2:
            raise ValueError("Requires a clean tree and a non-merge HEAD with one parent")
        summary += "Create a new commit reversing this change\n" + git("show", *opts, "--stat", head)
        cmd = ["revert", "--no-edit", head]
    else:
        raise ValueError(operation)
    return summary, cmd


def mutate(operation, path, value, token=""):
    summary, cmd = plan(operation, path, value)
    expected = hashlib.sha256(summary.encode()).hexdigest()
    if not token:
        return dict(message=summary, token=expected)
    if expected != token:
        raise ValueError("Repository changed · review again")
    return dict(message=git(*cmd).strip() or operation + " complete")


CLASS_SCOPES = {"class_declaration", "object_declaration", "companion_object", "object_literal"}


def ancestors(node):
    parent = node.parent
    while parent:
        yield parent
        parent = parent.parent


def variable_scope(node):
    parent = node.parent
    if parent.type == "class_parameter" and any(c.type in ("val", "var") for c in parent.children):
        return next((p for p in ancestors(parent) if p.type in CLASS_SCOPES), None)
    if parent.type != "variable_declaration" or parent.parent.type != "property_declaration":
        return None
    container = parent.parent.parent
    if container.type == "ERROR" and container.parent:
        container = container.parent
    if container.type in ("class_body", "enum_class_body"):
        return container.parent
    if container.type in ("block", "lambda_literal"):
        return container
    return None


def variable_reference(ref, target, scope):
    if ref == target:
        return False
    parent = ref.parent
    local = scope.type in ("block", "lambda_literal")
    if local and ref.start_byte < target.parent.parent.end_byte:
        return False
    if parent.type in ("variable_declaration", "parameter", "class_parameter", "user_type"):
        return False
    if parent.child_by_field_name("name") == ref:
        return False
    if parent.type == "value_argument" and parent.children[0] == ref and any(
            c.type == "=" for c in parent.children):
        return False
    qualified = parent.type == "navigation_expression" and parent.named_children[-1] == ref
    if qualified and (local or parent.named_children[0].type != "this_expression"):
        return False
    for ancestor in ancestors(ref):
        if ancestor == scope:
            return True
        if ancestor.type in CLASS_SCOPES:
            return False
        if qualified:
            continue
        if ancestor.type in ("function_declaration", "lambda_literal"):
            for group in ancestor.named_children:
                if group.type in ("function_value_parameters", "lambda_parameters"):
                    for param in group.named_children:
                        if param.type in ("parameter", "variable_declaration") and any(
                                c.type == "identifier" and c.text == target.text for c in param.children):
                            return False
        if ancestor.type in ("block", "lambda_literal"):
            for stmt in ancestor.named_children:
                if stmt.end_byte > ref.start_byte:
                    break
                if stmt.type == "property_declaration" and any(
                        child.type == "variable_declaration" and child.named_children[0].text == target.text
                        for child in stmt.named_children if child.named_child_count):
                    return False
    return False


def usages(path, name, offset):
    import tree_sitter as ts
    import tree_sitter_kotlin as kt
    lang = ts.Language(kt.language())
    parser = ts.Parser(lang)
    query = lang.query("(identifier) @id")

    def declaration(node):
        parent = node.parent
        if parent.type == "enum_entry":
            return next(
                (c for c in parent.children if c.type == "identifier"), None) == node
        return parent.type in ("class_declaration", "object_declaration") and (
            parent.child_by_field_name("name") == node)

    source = Path(path).read_bytes()
    start = int(offset)
    if source[start:start+1] != name.encode()[:1]:
        return {}
    tree = parser.parse(source)
    node = tree.root_node.descendant_for_byte_range(start, start + 1)
    # Contextual keywords (data, get, etc.) can also be ordinary identifiers.
    if node and (not node.is_named or node.type in ("boolean_literal", "null_literal")):
        return dict(skipNavigation=True)
    if not node or node.type != "identifier" or node.text.decode().strip("`") != name:
        return {}
    function = node.parent.type == "function_declaration" and node.parent.child_by_field_name("name") == node
    scope = variable_scope(node)
    if function:
        modifiers = next((c for c in node.parent.children if c.type == "modifiers"), None)
        private = modifiers and any(c.text == b"private" for c in modifiers.children)
        if node.parent.parent.type == "block":
            scope = node.parent.parent
        elif private:
            scope = node.parent.parent if node.parent.parent.type == "class_body" else tree.root_node
    if scope:
        files = [path]
    elif function or declaration(node):
        paths = git("grep", "-lzIF", "--untracked", "--exclude-standard", "-e", name, ok=(0, 1))
        files = sorted(f for f in paths.split("\0") if f.endswith((".kt", ".kts")))
    else:
        return {}
    hits = []
    for file in files:
        data = source if scope else Path(file).read_bytes()
        lines = data.split(b"\n")
        root = scope or parser.parse(data).root_node
        for ref in sorted(query.captures(root).get("id", []), key=lambda n: n.start_byte):
            if ref.text.decode().strip("`") != name or declaration(ref):
                continue
            if function:
                target = ref
                parent = ref.parent
                if parent.type == "navigation_expression" and parent.named_children[-1] == ref:
                    if any(c.type == "::" for c in parent.children):
                        parent = None
                    else:
                        target, parent = parent, parent.parent
                if parent and not (
                    parent.type == "call_expression" and parent.named_children[0] == target
                    or parent.type == "callable_reference" and parent.named_children[-1] == ref
                ):
                    continue
            elif scope and not variable_reference(ref, node, scope):
                continue
            row, col = ref.start_point
            line = lines[row]
            column = len(line[:col].decode().encode("utf-16-le")) // 2
            hits.append(dict(path=file, line=row+1, column=column,
                             title=line.decode().strip()[:180]))
    return dict(hits=hits)


def history(ref, limit):
    refs = git("for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes", "refs/tags").splitlines()
    if ref and ref not in refs:
        raise ValueError("Unknown reference")
    count = int(limit)
    revisions = [ref] if ref else ["--all"]
    if not ref and git("rev-parse", "--verify", "-q", "HEAD", ok=(0, 1)).strip():
        revisions.append("HEAD")
    raw = git("log", "--topo-order", "--decorate=short", "--no-show-signature",
              "-z", "--format=%H%x00%P%x00%s%x00%an%x00%at%x00%D",
              "-n", str(count+1), *revisions, "--")
    fields = iter(raw.split("\0"))
    commits, lanes = [], []
    for oid, parents, subject, author, date, labels in zip(*[fields]*6):
        before = lanes.copy()
        if oid not in lanes:
            lanes.append(oid)
        lane = lanes.index(oid)
        lanes.pop(lane)
        for i, parent in enumerate(parents.split()):
            if parent not in lanes:
                lanes.insert(lane+i, parent)
        edges = [[i, lanes.index(key)] for i, key in enumerate(before) if key != oid]
        edges += [[lane, lanes.index(p)] for p in parents.split()]
        commits.append(dict(id=oid, subject=subject, author=author, date=int(date),
                            labels=labels, lane=lane, incoming=oid in before, edges=edges))
    return dict(refs=refs, commits=commits[:count], more=len(commits)>count)


def commit_files(oid):
    if not re.fullmatch(r"[a-f0-9]{40,64}", oid):
        raise ValueError("Invalid revision")
    parents, message = git("show", "-s", "--no-show-signature", "--format=%P%x00%B", oid).split("\0", 1)
    parent = parents.split()[0] if parents else ""
    revisions = [parent, oid] if parent else [oid]
    records = iter(git("diff-tree", "--root", "--no-commit-id", "--raw", "--no-abbrev",
                       "-r", "-M", "-z", *revisions, "--").split("\0"))
    files = []
    for header in records:
        if not header:
            break
        oldmode, mode, old, new, status = header.split()
        path = next(records)
        previous = path
        if status.startswith(("R", "C")):
            path = next(records)
        files.append(dict(path=path, previous=previous, kind=status[0], old=old, new=new,
                          modes=oldmode[1:]+" → "+mode))
    return dict(parent=parent, message=message.strip(), changeset=files)


def revision_diff(old, new):
    blobs = []
    for oid in (old, new):
        if not re.fullmatch(r"[a-f0-9]{40,64}", oid):
            raise ValueError("Invalid blob")
        if not oid.strip("0"):
            blobs.append(None)
            continue
        if git("cat-file", "-t", oid).strip() != "blob":
            return dict(message="Submodule change")
        if int(git("cat-file", "-s", oid)) > 2000000:
            return dict(message="Preview limited to 2 MB per side")
        blobs.append(oid)
    if old == new:
        return dict(message="Identical contents")
    if None in blobs:
        value = git("cat-file", "blob", new if blobs[0] is None else old)
        if "\0" in value:
            return dict(message="Binary file")
        prefix = "+" if blobs[0] is None else "-"
        patch = ["@@ -1 +1 @@"] + [prefix+s for s in value.removesuffix("\n").split("\n")] if value else []
    else:
        patch = git("diff", "--no-color", "--no-ext-diff", "--no-textconv", "-U5", old, new).split("\n")
    return patch_rows(patch)


def patch_rows(patch):
    rows, left, right = [], [], []
    def flush():
        for i in range(max(len(left), len(right))):
            rows.append(dict(a=left[i] if i<len(left) else None,
                             b=right[i] if i<len(right) else None, group=group))
        left.clear()
        right.clear()
    group = 0
    for line in patch:
        match = re.match(r"^@@ -(\d+)(?:,\d+)? \+(\d+)", line)
        if match:
            flush()
            group += 1
            a, b = map(int, match.groups())
        elif group and line.startswith("-"):
            left.append([str(a), line[1:]])
            a += 1
        elif group and line.startswith("+"):
            right.append([str(b), line[1:]])
            b += 1
        elif group and line.startswith(" "):
            flush()
            rows.append(dict(a=[str(a), line[1:]], b=[str(b), line[1:]], group=0))
            a += 1
            b += 1
        elif group and line.startswith("\\") and (left or right):
            (right or left)[-1][1] += "  ⏎ missing"
    flush()
    return dict(lines=rows, message="Binary file or empty contents" if not rows else "")


def markers(path, current):
    if len(current) > 4_000_000:
        return []
    ref = "HEAD:" + path
    size = git("cat-file", "-s", ref, ok=(0, 128)).strip()
    if not size:
        count = len(current.split(b"\n")) - int(current.endswith(b"\n"))
        return [[1, count]] if current else []
    if int(size) > 4_000_000:
        return []
    original = git("cat-file", "blob", ref).encode()
    if original == current:
        return []
    diff = buffer_diff(original, current, 0)
    if diff.returncode != 1:
        return []
    return [[int(start), int(count or 1)] for start, count in
            re.findall(rb"^@@ -[0-9,]+ \+(\d+)(?:,(\d+))? @@", diff.stdout, re.M)]


def buffer_diff(original, current, context):
    with tempfile.NamedTemporaryFile() as base:
        base.write(original)
        base.flush()
        diff = subprocess.run(["git", "diff", "--no-index", "--no-color", "--no-ext-diff",
                               "--no-textconv", "--ignore-cr-at-eol", f"-U{context}", base.name, "-"],
                              input=current, capture_output=True)
    return diff


def local_diff(path, current=None):
    limit = 2_000_000
    file = Path(path)
    if file.is_absolute() or ".." in file.parts or file.resolve() != Path.cwd() / file:
        return dict(message="Unsupported path")
    if current is None:
        if file.exists() and not file.is_file():
            return dict(message="Not a regular file")
        if file.exists():
            with file.open("rb") as stream:
                current = stream.read(limit + 1)
        else:
            current = b""
    ref = "HEAD:" + path
    size = git("cat-file", "-s", ref, ok=(0, 128)).strip()
    if len(current) > limit or (size and int(size) > limit):
        return dict(message="Preview limited to 2 MB per side")
    original = git("cat-file", "blob", ref).encode() if size else b""
    if b"\0" in original or b"\0" in current:
        return dict(message="Binary file")
    diff = buffer_diff(original, current, 5)
    if diff.returncode == 0:
        return dict(message="Identical contents")
    if diff.returncode != 1:
        raise ValueError(diff.stderr.decode(errors="replace"))
    return patch_rows(diff.stdout.decode(errors="replace").split("\n"))


def run(action, *args):
    if action == "local-diff":
        return local_diff(args[0], sys.stdin.buffer.read() if args[1] == "editor" else None)
    if action == "markers":
        return dict(hunks=markers(args[0], sys.stdin.buffer.read()))
    if action == "commit-selected":
        return commit_selected(*args)
    if action == "last-message":
        return dict(message=git("log", "-1", "--format=%B").strip())
    if action == "history":
        return history(*args)
    if action == "commit-files":
        return commit_files(*args)
    if action == "revision-diff":
        return revision_diff(*args)
    if action == "usages":
        return usages(*args)
    if action == "git":
        return mutate(*args)
    if action == "inventory":
        return inventory()
    if action in ("warm", "lookup"):
        common = Path(git("rev-parse", "--git-common-dir").rstrip("\n")).resolve()
        cache = Path.home() / "Library/Caches/StupidJ"
        cache.mkdir(parents=True, exist_ok=True, mode=0o700)
        db = sqlite3.connect(cache / (hashlib.sha256(bytes(common)).hexdigest()+".v2.db"), timeout=30)
        start = time.monotonic()
        n = index(db)
        msg = f"{n} parsed · {round((time.monotonic()-start)*1000)} ms"
        return dict(message=msg, hits=lookup(db, *args) if action == "lookup" else [])
    if action == "search":
        if not args[0]:
            return dict(hits=[])
        hits = []
        with subprocess.Popen(["git","grep","-nIzF","--untracked","--exclude-standard",
                               "-e",args[0]], stdout=subprocess.PIPE) as proc:
            for raw in proc.stdout:
                row = raw.decode(errors="replace")
                if row.count("\0") >= 2:
                    path, line, title = row.split("\0", 2)
                    hits.append(dict(path=path, line=int(line), title=title.strip()[:180]))
                    if len(hits) == 200:
                        proc.terminate()
                        break
        if len(hits) < 200 and proc.returncode not in (0,1):
            raise ValueError("git grep failed")
        return dict(hits=hits)
    if action == "diff":
        base, path = args
        opts = ["diff", "--no-ext-diff", "--no-textconv", "--no-color"]
        if base:
            oid = git("rev-parse", "--verify", "--end-of-options", base+"^{commit}").strip()
            return dict(message=git(*opts, oid+"...HEAD", "--"))
        return dict(message="STAGED\n"+git(*opts, "--cached", "--", path)+
                    "\nWORKING TREE\n"+git(*opts, "--", path))
    raise ValueError(action)


if __name__ == "__main__":
    try:
        print(json.dumps(run(*sys.argv[1:])))
    except Exception as error:
        print(json.dumps(dict(error=str(error))))
