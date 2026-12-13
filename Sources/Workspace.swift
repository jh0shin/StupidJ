import AppKit
import CryptoKit
import SwiftUI

struct Hit: Codable, Hashable {
  let path: String
  var title = ""
  var line: Int? = nil
  var column: Int?
  var digest: String?
  var file: String { (path as NSString).lastPathComponent }
}
struct Reply: Decodable {
  var hunks: [[Int]]?
  var commits: [Revision]?
  var refs: [String]?
  var more: Bool?
  var parent: String?
  var changeset: [Change]?
  var lines: [PatchRow]?
  var skipNavigation: Bool?
  var token: String?
  var error: String?
  var message: String?
  var trees: [Hit]?
  var hits: [Hit]?
  var files: [String]?
  var changes: [String: String]?
  var branches: [String]?
}
struct Session: Codable {
  var tabs = [String]()
  var offsets = [String: Int]()
  var active = ""
}
enum Mode: String, CaseIterable {
  case files = "Files"
  case search = "Search"
  case commit = "Commit"

  case usages = "Usages"
  case symbols = "Symbols"
}

@MainActor final class Workspace: NSObject, ObservableObject, NSTextViewDelegate, NSWindowDelegate {
  let headerViews = NSHashTable<HeaderHitView>.weakObjects()
  let projectRows = NSHashTable<ProjectRowView>.weakObjects()
  let fileTabViews = NSHashTable<FileTabHitView>.weakObjects()
  var picker: QuickPicker?
  let kotlin = KotlinClient()
  var kotlinEpoch = 0
  var kotlinPaused = false
  @Published var precise = false
  @Published var kotlinState = "Kotlin LSP"
  let editor = CodeTextView()
  let queue = DispatchQueue(label: "nano.index", qos: .userInitiated)
  @Published var busy = false
  @Published var lintTask: Process?
  @Published var root = ""
  @Published var info = Reply()
  @Published var session = Session()
  @Published var mode = Mode.files
  @Published var changeSelection = ChangeSelection()
  var changeListFocused = false
  var displayPreview: String { patch?.file.path ?? preview }
  @Published var commitDraft = CommitDraft()
  @Published var gitRefresh = 0
  @Published var gitVisible = false { didSet { changeListFocused = false } }
  weak var gitDivider: GitDividerView?
  @Published var patch: Patch?
  @Published var sidebarVisible = true

  func toggleSidebar(_ target: Mode) {
    changeListFocused = false
    if mode == target {
      sidebarVisible.toggle()
    } else {
      mode = target
      sidebarVisible = true
    }
  }

  @Published var query = ""
  @Published var rows = [Hit]()
  @Published var status = "Open a Git repository"
  @Published var base = ""
  @Published var dirty = false
  @Published var preview = ""
  @Published var line = 1
  struct Draft {
    let text: String
    let original: String
  }
  @Published private(set) var drafts = [String: Draft]()
  var hasDrafts: Bool { !drafts.isEmpty }
  var original = ""
  var back = [Hit](), forward = [Hit]()
  var generation = 0
  var request = 0
  var scroll = NSScrollView()
  lazy var gutter = Gutter(editor, scroll)
  var path: String { session.active }
  var unsavedPath: String? { dirty && preview.isEmpty && !path.isEmpty ? path : nil }

  // Keep the on-disk Git status separate from editor-only changes.
  var visibleChanges: [String: String] {
    var changes = info.changes ?? [:]
    for file in drafts.keys { changes[file] = "● " + (changes[file] ?? "M") }
    return changes
  }
  var branch: String { info.trees?.first { $0.path == root }?.title ?? "Worktree" }
  var key: String { "session:" + root }

  override init() {
    super.init()
    editor.isRichText = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isEditable = false
    editor.allowsUndo = true
    editor.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    editor.backgroundColor = NSColor(rgb: 0x1E1F22)
    editor.textColor = NSColor(rgb: 0xBCBEC4)
    editor.insertionPointColor = NSColor(rgb: 0xEEEEEE)
    editor.selectedTextAttributes = [.backgroundColor: NSColor(rgb: 0x214283)]
    editor.textContainerInset = NSSize(width: 8, height: 10)
    let style = NSMutableParagraphStyle()
    style.lineSpacing = 3
    editor.defaultParagraphStyle = style
    editor.isVerticallyResizable = true
    editor.autoresizingMask = [.width]
    editor.textContainer?.widthTracksTextView = true
    editor.delegate = self
    scroll.hasVerticalScroller = true
    scroll.documentView = editor
    scroll.verticalRulerView = gutter
    scroll.hasVerticalRuler = true
    scroll.rulersVisible = true
  }

  func call(_ args: [String], input: String? = nil, onError: ((String) -> Void)? = nil, then: @escaping (Reply) -> Void) {
    let dir = root
    let token = generation
    guard !dir.isEmpty else { return }
    let resources = Bundle.main.resourceURL!
    queue.async {
      let task = Process()
      let pipe = Pipe()
      task.executableURL = resources.appendingPathComponent("python")
      task.arguments = ["-I", resources.appendingPathComponent("engine.py").path] + args
      task.currentDirectoryURL = URL(fileURLWithPath: dir)
      task.standardOutput = pipe
      let stdin = input == nil ? nil : Pipe()
      if let stdin { task.standardInput = stdin }
      let reply: Reply
      do {
        try task.run()
        if let stdin, let input {
          let writer = stdin.fileHandleForWriting
          _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
          try? writer.write(contentsOf: Data(input.utf8))
          try? writer.close()
        }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        reply = try JSONDecoder().decode(Reply.self, from: bytes)
      } catch { reply = Reply(error: error.localizedDescription) }
      DispatchQueue.main.async {
        guard token == self.generation else { return }
        if args.first == "markers" && reply.error != nil { return }
        if let error = reply.error {
          if args.first == "git" { self.busy = false }
          onError?(error)
          self.status = error
          return
        }
        then(reply)
      }
    }
  }

  weak var projects: App?
  func windowWillClose(_ notification: Notification) { projects?.closed(self) }
  func choose() {
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    if p.runModal() == .OK, let url = p.url { projects?.openProject(url.path, from: self) }
  }
  func persist() {
    guard !root.isEmpty, info.files != nil else { return }
    if preview.isEmpty && !path.isEmpty { session.offsets[path] = editor.selectedRange().location }
    UserDefaults.standard.set(try? JSONEncoder().encode(session), forKey: key)
  }
  func load(_ folder: String) {
    guard !busy, canLeave() else { return }
    picker?.close()
    if precise && folder != root && info.trees?.contains(where: { $0.path == folder }) != true {
      stopKotlin()
    }
    persist()
    generation += 1
    request += 1
    let nextRoot = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
    if nextRoot != root { commitDraft = CommitDraft() }
    changeSelection = ChangeSelection()
    changeListFocused = false
    root = nextRoot
    projects?.updateTitle(self)
    info = Reply()
    session = Session()
    back = []
    forward = []
    rows = []
    query = ""
    base = ""
    mode = .files
    show("", title: "")
    status = "Reading worktrees…"
    call(["inventory"]) { [self] r in
      info = r
      if let actual = r.trees?.filter({ root.hasPrefix($0.path + "/") }).max(by: {
        $0.path.count < $1.path.count
      }),
        !((r.trees ?? []).contains { $0.path == root })
      {
        load(actual.path)
        return
      }
      UserDefaults.standard.set(root, forKey: "last")
      if let data = UserDefaults.standard.data(forKey: key),
        var saved = try? JSONDecoder().decode(Session.self, from: data)
      {
        let files = Set(r.files ?? [])
        saved.tabs.removeAll { !files.contains($0) }
        let active = saved.active
        saved.active = ""
        session = saved
        if files.contains(active) { open(Hit(path: active)) }
      }
      filter()
      if let picker {
        picker.update()
        picker.panel?.makeFirstResponder(picker.input)
      }
      if !kotlinPaused, r.files?.contains(where: { $0.hasSuffix(".kt") || $0.hasSuffix(".kts") }) == true {
        precise = true
      }
      if precise {
        syncKotlin()
        return
      }
      status = "Indexing Kotlin…"
      call(["warm"]) { [self] result in status = result.message ?? "" }
    }
  }
  func filter() {
    if mode == .files {
      let words = query.lowercased().split(separator: " ")
      let matches = (info.files ?? []).lazy.filter { file in
        words.allSatisfy { file.localizedCaseInsensitiveContains(String($0)) }
      }
      rows = matches.prefix(500).map { Hit(path: $0) }

    }
  }
  func search() {
    if mode == .files {
      if let first = rows.first { open(first) }
      return
    }
    guard mode == .search, !query.isEmpty else { return }
    request += 1
    let id = request
    status = "Searching…"
    call(["search", query]) { [self] r in
      guard id == request && mode == .search else { return }
      rows = r.hits ?? []
      status = "\(rows.count) matches · limit 200"
    }
  }
  func diff(_ file: String = "") {
    if !file.isEmpty {
      let live = unsavedPath == file

      request += 1
      let id = request
      let buffer = drafts[file]?.text
      call(["local-diff", file, buffer != nil ? "editor" : "disk"], input: buffer) { [self] result in
        guard id == request, buffer == drafts[file]?.text else { return }
        persist()
        if !live { show("", title: file) }
        let change = Change(path: file, previous: file, kind: "", old: "", new: "", modes: "")
        patch = Patch(file: change, parent: "HEAD", commit: buffer != nil ? "Editor" : "Working tree", data: result)
      }
      return
    }
    guard !base.isEmpty else { return }
    request += 1
    let id = request
    call(["diff", base, ""]) { [self] r in
      guard id == request else { return }
      persist()
      show(r.message ?? "", title: base + " … HEAD")
    }
  }
  func show(_ value: String, title: String) {
    patch = nil
    preview = title
    original = value
    editor.isEditable = title.isEmpty && !path.isEmpty
    editor.string = value
    gutter.update()
    gutter.hunks = []
    refreshMarkers()
    line = 1
    editor.undoManager?.removeAllActions()
    dirty = false
    paint()
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.scrollToBeginningOfDocument(nil)
  }
  func paint() {
    guard let layout = editor.layoutManager else { return }
    let text = editor.string as NSString
    let all = NSRange(location: 0, length: text.length)
    layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
    guard text.length < 300000 else { return }
    let patterns: [(String, NSColor)] =
      preview.isEmpty
      ? [
        (
          #"\b(class|interface|object|fun|var|val|override|open|abstract|private|internal|public|protected|import|package|data|return|if|else|for|when|in|is|as|this|null|true|false|suspend|companion|throw|try|catch)\b"#,
          NSColor(rgb: 0xCF8E6D)
        ),
        (#"\b\d+(?:\.\d+)?[Lf]?\b"#, NSColor(rgb: 0x2AACB8)),
        (#"(?<=fun )\w+"#, NSColor(rgb: 0x56A8F5)),
        (#"(?<=val )\w+"#, NSColor(rgb: 0xC77DBB)),
        (#"@\w+"#, NSColor(rgb: 0xB3AE60)), (#""[^"\n]*""#, NSColor(rgb: 0x6AAB73)),
        (#"//.*"#, NSColor(rgb: 0x7A7E85)),
      ] : [(#"(?m)^\+.*"#, .systemGreen), (#"(?m)^-.*"#, .systemRed), (#"(?m)^@@.*"#, .systemBlue)]
    for (pattern, color) in patterns {
      let regex = try! NSRegularExpression(pattern: pattern)
      for m in regex.matches(in: editor.string, range: all) {
        layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: m.range)
      }
    }
  }
  private var markerRevision = 0
  func refreshMarkers() {
    markerRevision += 1
    let revision = markerRevision
    guard editor.isEditable else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
      guard let self, revision == self.markerRevision else { return }
      self.call(["markers", self.path], input: self.editor.string) { [weak self] result in
        guard let self, revision == self.markerRevision else { return }
        self.gutter.hunks = result.hunks ?? []
      }
    }
  }

  func textDidChange(_ notification: Notification) {
    gutter.update()
    refreshMarkers()
    dirty = !editor.string.utf8.elementsEqual(original.utf8)
    if !path.isEmpty && preview.isEmpty {
      drafts[path] = dirty ? Draft(text: editor.string, original: original) : nil
    }
    if editor.string.utf8.count < 50000 { paint() }
  }
  func textViewDidChangeSelection(_ notification: Notification) {
    line = gutter.number(at: editor.selectedRange().location)
    editor.needsDisplay = true
    gutter.redraw()
  }
  func fileURL(_ file: String) -> URL? {
    let url = URL(fileURLWithPath: root).appendingPathComponent(file)
    guard url.resolvingSymlinksInPath().path == url.path, url.path.hasPrefix(root + "/") else {
      return nil
    }
    return url
  }
  func save() {
    if preview.isEmpty && dirty { saveDraft(path) }
  }
  func saveDraft(_ path: String, refresh: Bool = true) {
    guard let draft = drafts[path] else { return }
    guard let url = fileURL(path) else {
      status = "Invalid file path"
      return
    }
    do {
      guard try Data(contentsOf: url) == Data(draft.original.utf8) else {
        status = "File changed on disk · save cancelled"
        return
      }
      try draft.text.write(to: url, atomically: true, encoding: .utf8)
      drafts[path] = nil
      if self.path == path && preview.isEmpty {
        original = draft.text
        dirty = false
      }
      // Keep the row and its checkbox while Git refreshes after a save.
      if info.changes?[path] == nil { info.changes?[path] = " M" }
      status = "Saved"
      guard refresh else { return }
      call(["inventory"]) { [self] r in
        info = r
        filter()
      }
    } catch { status = error.localizedDescription }
  }
  func canLeave(quitting: Bool = false, only file: String? = nil) -> Bool {
    let files = file.map { [$0] } ?? drafts.keys.sorted()
    // Defer discards until every prompt succeeds, in case a later one is cancelled.
    for name in files where drafts[name] != nil {
      let alert = NSAlert()
      alert.messageText = "Save changes to \(name)?"
      for label in ["Save", "Cancel", "Discard"] { alert.addButton(withTitle: label) }
      switch alert.runModal() {
      case .alertFirstButtonReturn:
        saveDraft(name)
        if drafts[name] != nil { return false }
      case .alertThirdButtonReturn: continue
      default: return false
      }
    }
    if !quitting {
      for name in files where drafts[name] != nil {
        drafts[name] = nil
        if name == path && preview.isEmpty { show(original, title: "") }
      }
    }
    return true
  }
  func closeFile(_ file: String) {
    if file == path && preview.isEmpty { closeTab(); return }
    guard canLeave(only: file) else { return }
    session.tabs.removeAll { $0 == file }
    if path == file { session.active = "" }
    persist()
  }
  func windowShouldClose(_ sender: NSWindow) -> Bool { !busy && canLeave() }
  func open(_ hit: Hit, record: Bool = true) {
    guard let url = fileURL(hit.path) else { return }
    do {
      let value: String
      if let draft = drafts[hit.path] {
        value = draft.text
      } else {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 < 4_000_000 else {
          status = "File over 4 MB"
          return
        }
        let bytes = try Data(contentsOf: url)
        if let digest = hit.digest,
          SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() != digest
        {
          status = "Declaration changed · retry ⌘B"
          return
        }
        guard !bytes.contains(0), let decoded = String(data: bytes, encoding: .utf8) else {
          status = "Only UTF-8 text is supported"
          return
        }
        value = decoded
      }
      request += 1
      if preview.isEmpty && !path.isEmpty {
        if record {
          back.append(currentLocation)
          forward = []
        }
        persist()
      }
      if !session.tabs.contains(hit.path) { session.tabs.append(hit.path) }
      session.active = hit.path
      show(value, title: "")
      if let draft = drafts[path] {
        original = draft.original
        dirty = true
      }
      var pos = min(session.offsets[path] ?? 0, (value as NSString).length)
      if let target = hit.line {
        pos = 0
        let s = value as NSString
        for _ in 1..<max(1, target) where pos < s.length {
          pos = NSMaxRange(s.lineRange(for: NSRange(location: pos, length: 0)))
        }
      }
      pos = min((value as NSString).length, pos + (hit.column ?? 0))
      let range = NSRange(location: pos, length: 0)
      editor.setSelectedRange(range)
      editor.scrollRangeToVisible(range)
      if picker == nil { editor.window?.makeFirstResponder(editor) }
    } catch { status = error.localizedDescription }
  }
  private var currentLocation: Hit {
    let offset = editor.selectedRange().location
    let row = (editor.string as NSString).lineRange(for: NSRange(location: offset, length: 0))
    return Hit(path: path, line: gutter.number(at: offset), column: offset - row.location)
  }
  func navigate(_ previous: Bool) {
    guard previous ? !back.isEmpty : !forward.isEmpty else { return }
    let here = currentLocation
    if previous, let h = back.popLast() {
      forward.append(here)
      open(h, record: false)
    } else if !previous, let h = forward.popLast() {
      back.append(here)
      open(h, record: false)
    }
  }
  func closeTab() {
    if patch != nil && preview.isEmpty {
      request += 1
      patch = nil
      editor.window?.makeFirstResponder(editor)
      return
    }
    guard !preview.isEmpty || canLeave(only: path) else { return }
    request += 1
    if preview.isEmpty { session.tabs.removeAll { $0 == path } }
    let next = preview.isEmpty ? session.tabs.last : (path.isEmpty ? nil : path)
    session.active = ""
    show("", title: "")
    if let next { open(Hit(path: next)) }
  }
  func jump() {
    guard !path.isEmpty, preview.isEmpty else { return }
    if dirty {
      status = "Save before navigating · ⌘S"
      return
    }
    let text = editor.string as NSString
    let p = editor.selectedRange().location
    let range = text.lineRange(for: NSRange(location: p, length: 0))
    let str = text.substring(with: range) as NSString
    let regex = try! NSRegularExpression(pattern: #"\w+"#)
    guard
      let word = regex.matches(in: str as String, range: NSRange(location: 0, length: str.length))
        .first(where: {
          $0.range.location <= p - range.location && NSMaxRange($0.range) >= p - range.location
        })
    else { return }
    let name = str.substring(with: word.range)
    let prefix = str.substring(to: word.range.location)
    let receiver =
      prefix.last == "."
      ? String(
        prefix.dropLast().reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
      : ""
    request += 1
    let position = range.location + word.range.location
    if path.hasSuffix(".kt") || path.hasSuffix(".kts") {
      let id = request
      let selection = editor.selectedRange()
      call(["usages", path, name, String(text.substring(to: position).utf8.count)]) { [self] reply in
        guard request == id, !dirty, editor.selectedRange() == selection else { return }
        guard reply.skipNavigation != true else { return }
        if let hits = reply.hits {
          status = "\(name) · \(hits.count) usage candidates"
          if !hits.isEmpty { present(.usages, hits: hits) }
        } else if precise {
          definition(name, position: position)
        } else {
          lookup(name, receiver: receiver)
        }
      }
      return
    }
    lookup(name, receiver: receiver)
  }
  func lookup(_ name: String, receiver: String) {
    let id = request
    status = "Looking up \(name)…"
    call(["lookup", path, name, receiver]) { [self] result in
      guard request == id else { return }
      let hits = result.hits ?? []
      status = "\(hits.count) candidates · \(result.message ?? "")"
      if hits.count == 1 {
        open(hits[0])
      } else if hits.isEmpty {
        present(.search, term: name)
      } else {
        present(.symbols, hits: hits)
      }
    }
  }
}
