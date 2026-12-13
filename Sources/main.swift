import AppKit
import SwiftUI

struct Code: NSViewRepresentable {
  let model: Workspace
  func makeNSView(context: Context) -> NSScrollView { model.scroll }
  func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

struct WorkspaceView: View {
  @ObservedObject var m: Workspace

  @AppStorage("gitPanelHeight") private var gitHeight = 310.0
  var project: String { m.root.isEmpty ? "Open Project" : (m.root as NSString).lastPathComponent }
  func icon(_ name: String, _ title: String, _ action: @escaping () -> Void) -> some View {
    headerIcon(name, title, action)
  }

  private func headerButton<Label: View>(_ title: String, _ action: @escaping () -> Void,
    @ViewBuilder label: () -> Label) -> some View {
    Button(action: action, label: label).buttonStyle(.plain)
      .background(HeaderInput(model: m, title: title, action: { _ in action() }))
      .allowsHitTesting(false).help(title)
  }

  private func headerIcon(_ name: String, _ title: String, _ action: @escaping () -> Void) -> some View {
    headerButton(title, action) {
      Image(systemName: name).frame(width: 24, height: 24)
    }.accessibilityLabel(title)
  }

  var header: some View {
    HStack(spacing: 9) {
      headerButton("Open Project", m.choose) {
        HStack(spacing: 7) {
          Text(String(project.prefix(2)).uppercased()).font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white).frame(width: 24, height: 24)
            .background(
              LinearGradient(
                colors: [Color(rgb: 0x8664D7), Color(rgb: 0x4B64BF)], startPoint: .topLeading,
                endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 6))
          Text(project).fontWeight(.semibold).lineLimit(1)
          Image(systemName: "chevron.down").font(.caption2)
        }
      }
      Divider().frame(height: 18)
      Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.muted)
      Menu(m.branch) {
        ForEach(m.info.trees ?? [], id: \.path) { tree in
          Button(tree.title + "    " + tree.path) { m.projects?.switchTree(tree.path, in: m) }
        }
      }.menuStyle(.borderlessButton).fixedSize()
        .background(HeaderInput(model: m, title: "Worktree", action: { [m] in $0.showTrees(m) }))
        .allowsHitTesting(false).disabled(m.root.isEmpty)
      headerIcon("arrow.left", "Back  ⌘[") { m.navigate(true) }
      headerIcon("arrow.right", "Forward  ⌘]") { m.navigate(false) }
      Spacer()
      headerButton("Kotlin LSP  ⌘K", m.toggleKotlin) {
        HStack(spacing: 6) {
          Circle().fill(
            !m.precise
              ? Color.muted : m.kotlinState == "Kotlin LSP" ? Color(rgb: 0x73BC75) : .orange
          ).frame(width: 7, height: 7)
          Text(m.kotlinState).font(.system(size: 12, weight: .medium))
        }.padding(.horizontal, 9).frame(height: 26).background(
          Color(rgb: 0x393B40), in: RoundedRectangle(cornerRadius: 5))
      }.disabled(m.info.files == nil).help(
        m.precise ? "Stop Kotlin LSP  ⌘K" : "Enable Kotlin LSP  ⌘K")
      headerButton("ktlint", m.lint) {
        HStack(spacing: 6) {
          Image(systemName: m.lintTask == nil ? "play.fill" : "stop.fill").foregroundStyle(
            m.lintTask == nil ? Color(rgb: 0x64BC68) : .red)
          Text(m.lintTask == nil ? "ktlint" : "Stop")
        }
      }.disabled(m.root.isEmpty)
      Divider().frame(height: 18)
      headerIcon("magnifyingglass", "Find File  ⇧⌘O") { m.present(.files) }
      headerIcon("arrow.clockwise", "Refresh  ⌘R") { m.load(m.root) }.disabled(m.root.isEmpty)
      headerIcon("square.and.arrow.down", "Save  ⌘S", m.save).disabled(!m.dirty)
    }.padding(.horizontal, 12).frame(height: 42)
  }

  func railIcon(_ name: String, _ title: String, _ action: @escaping () -> Void) -> some View {
    headerButton(title, action) {
      Image(systemName: name).font(.system(size: 16)).frame(width: 32, height: 32)
    }.accessibilityLabel(title)
  }

  func railButton(_ name: String, _ title: String, _ mode: Mode) -> some View {
    railIcon(name, title) { m.toggleSidebar(mode) }
      .background(
        m.sidebarVisible && m.mode == mode ? Color.selectedRow : .clear,
        in: RoundedRectangle(cornerRadius: 6))
  }

  var rail: some View {
    VStack(spacing: 9) {
      railButton("folder", "Project  ⌘1", .files)
      railButton("magnifyingglass", "Find in Project", .search)
      headerButton("Commit  ⌘2", { m.toggleSidebar(.commit) }) {
        HStack(spacing: 0) {
          Rectangle().frame(width: 6, height: 1.5)
          Circle().stroke(lineWidth: 1.5).frame(width: 8, height: 8)
          Rectangle().frame(width: 6, height: 1.5)
        }.frame(width: 32, height: 32)
      }.accessibilityLabel("Commit  ⌘2")
        .background(m.sidebarVisible && m.mode == .commit ? Color.selectedRow : .clear,
          in: RoundedRectangle(cornerRadius: 6))
        .disabled(m.root.isEmpty)
      Spacer()
      railIcon("arrow.triangle.branch", "Git  ⌘9") { m.gitVisible.toggle() }
        .background(m.gitVisible ? Color.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 6))
        .disabled(m.root.isEmpty)
      railIcon("terminal", "Open Terminal") {
        NSWorkspace.shared.open(
          [URL(fileURLWithPath: m.root)],
          withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
          configuration: .init())
      }.disabled(m.root.isEmpty)
    }.padding(.vertical, 8).frame(width: 42)
  }
  var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 4) {
        Text(m.mode == .files ? "Project" : m.mode == .commit ? "Commit" : "Find").fontWeight(.semibold)
        Spacer()
        if m.mode == .files {
          icon("scope", "Select opened file") {
            NotificationCenter.default.post(name: .init("Reveal"), object: nil)
          }
          icon("arrow.down.right.and.arrow.up.left", "Collapse folders") {
            NotificationCenter.default.post(name: .init("Collapse"), object: nil)
          }
        }
        icon("minus", "Hide tool window") { m.sidebarVisible = false }
      }.padding(.horizontal, 10).frame(height: 36)
      if m.mode == .files {
        ProjectBrowser(m: m)
      } else if m.mode == .commit {
        CommitPanel(m: m)
      } else {
        results(false).padding(.horizontal, 10)
      }
    }.frame(
      minWidth: 215, idealWidth: 285, maxWidth: 430, maxHeight: .infinity, alignment: .topLeading)
  }
  func results(_ local: Bool) -> some View {
    let hits = local ? m.visibleChanges.sorted { $0.key < $1.key }.map { Hit(path: $0.key, title: $0.value) } : m.rows
    return VStack(alignment: .leading, spacing: 10) {
      if !local {
        TextField("Search text   ↩", text: $m.query).textFieldStyle(.roundedBorder).onSubmit {
          m.search()
        }
      }
      if local {
        HStack {
        Picker("Base", selection: $m.base) {
          Text("Choose branch").tag("")
          ForEach(m.info.branches ?? [], id: \.self) { Text($0).tag($0) }
        }
        Button("Compare with HEAD") { m.diff() }.disabled(m.base.isEmpty)
        Menu("Git actions") {
          Button("Commit staged…") { m.gitAction("Commit") }
          Button("Revert HEAD…") { m.gitAction("Revert HEAD") }
          Button("Rename branch…") { m.gitAction("Rename branch") }
          Button("Rename current file…") { m.gitAction("Rename file", m.path) }.disabled(
            m.path.isEmpty || !m.displayPreview.isEmpty)
        }
        }
        Text("LOCAL CHANGES").font(.caption.bold()).foregroundStyle(.secondary)
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
            HStack {
              let label = Group {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 5) {
                    if local { Text(hit.title).foregroundStyle(.orange).monospaced() }
                    Image(
                      systemName: hit.file.hasSuffix(".kt")
                        ? "chevron.left.forwardslash.chevron.right" : "doc"
                    ).font(.caption).foregroundStyle(.teal)
                    Text(hit.file + (hit.line.map { ":\($0)" } ?? "")).fontWeight(.medium)
                      .truncationMode(.middle)
                  }
                  Text(hit.path).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                  if hit.line != nil { Text(hit.title).font(.caption.monospaced()) }
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(
                  Rectangle())
              }
              if local {
                label.changeRow(m, path: hit.path, order: hits.map(\.path), source: "local") {
                  m.diff(hit.path)
                }
              } else {
                Button { m.open(hit) } label: { label }.buttonStyle(CanvasButtonStyle(model: m)).help(hit.path)
              }
              if local {
                Menu {
                  Button("Stage") { m.gitAction("Stage", hit.path) }
                  Button("Unstage") { m.gitAction("Unstage", hit.path) }
                } label: {
                  Image(systemName: "ellipsis")
                }.fixedSize()
              }
              if local && hit.title != "??" && hit.path != m.unsavedPath {
                Button("Diff") { m.diff(hit.path) }.controlSize(.small)
              }
            }.padding(6).background(
              m.path == hit.path ? Color.accentColor.opacity(0.16) : .clear,
              in: RoundedRectangle(cornerRadius: 6))
          }
        }
      }
      if hits.isEmpty && local {
        Text("No local changes").foregroundStyle(Color.muted).padding(.bottom, 10)
      }
    }
  }

  func tab(_ file: String) -> some View {
    let selected = file == m.path && m.displayPreview.isEmpty
    return HStack(spacing: 0) {
      Button {
        m.open(Hit(path: file))
      } label: {
        HStack(spacing: 6) {
          FileBadge(file: file)
          Text((file as NSString).lastPathComponent).foregroundStyle(
            selected ? Color.white : Color.muted)
          if m.drafts[file] != nil { Circle().fill(.orange).frame(width: 6, height: 6) }
        }.padding(.leading, 10).padding(.trailing, 6)
          .frame(height: 35).contentShape(Rectangle())
      }.buttonStyle(.plain).help(file)
      Button {
        m.closeFile(file)
      } label: {
        Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(Color.muted).frame(
          width: 16, height: 35)
          .padding(.trailing, 10).contentShape(Rectangle())
      }.buttonStyle(.plain)
    }.background(selected ? Color(rgb: 0x303238) : Color.canvas)
      .overlay(alignment: .bottom) { if selected { Color.highlight.frame(height: 3).allowsHitTesting(false) } }
      .overlay { FileTabInput(model: m, file: file) }
  }
  var tabs: some View {
    HStack(spacing: 2) {
      ScrollViewReader { reader in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 1) {
            ForEach(m.session.tabs, id: \.self) { file in tab(file).id(file) }
            if !m.displayPreview.isEmpty {
              HStack {
                Text("Diff · " + (m.displayPreview as NSString).lastPathComponent)
                icon("xmark", "Close Diff", m.closeTab)
              }
              .padding(.horizontal, 8).frame(height: 35).overlay(alignment: .bottom) {
                Color.highlight.frame(height: 3)
              }.id("diff")
            }
          }
        }.onChange(of: m.path) { reader.scrollTo(m.path) }.onChange(of: m.displayPreview) {
          reader.scrollTo(m.displayPreview.isEmpty ? m.path : "diff")
        }
      }
      icon("arrow.turn.down.right", "Go to declaration or find usages  ⌘B", m.jump).disabled(
        m.path.isEmpty || !m.displayPreview.isEmpty)
      Menu {
        ForEach(m.session.tabs, id: \.self) { path in Button(path) { m.open(Hit(path: path)) } }
      } label: {
        Image(systemName: "chevron.down")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }.padding(.trailing, 9).frame(height: 36)
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      HStack(spacing: 0) {
        rail
        GeometryReader { area in
          let maximum = max(195, area.size.height - 170 - 9)
          let height = min(maximum, max(195, gitHeight))
          VStack(spacing: 0) {
            HSplitView {
              if m.sidebarVisible { sidebar }
              VStack(spacing: 0) {
                tabs
                Color.dividerLine.frame(height: 1)
                Code(model: m).overlay {
                  if let patch = m.patch { PatchView(patch: patch).id(patch.id) }
                  if m.path.isEmpty && m.displayPreview.isEmpty {
                    VStack(spacing: 16) {
                      Text("StupidJ").font(.title2.bold())
                      if m.root.isEmpty {
                        Button("Open Project", action: m.choose).buttonStyle(.borderedProminent)
                      } else {
                        Text("Go to File      ⇧⌘O\nFind in Project      ⇧⌘F\nGo to Declaration      ⌘B")
                          .multilineTextAlignment(.trailing).lineSpacing(10).foregroundStyle(
                            Color.muted)
                      }
                    }
                  }
                }
              }.frame(minWidth: 475)
            }.frame(minHeight: 170, maxHeight: .infinity)
            if m.gitVisible {
              GitDivider(model: m, height: height, maximum: maximum) { gitHeight = $0 }
                .frame(height: 9)
              GitPanel(m: m, local: results(true)).id(m.generation)
                .frame(height: height)
            }
          }
        }.padding(.trailing, 7)
      }
      HStack(spacing: 12) {
        Text((m.displayPreview.isEmpty ? m.path : m.displayPreview).replacingOccurrences(of: "/", with: "  ›  "))
          .lineLimit(1).truncationMode(.middle).help(m.path)
        Spacer(minLength: 6)
        Text(m.status).lineLimit(1).help(m.status).frame(maxWidth: 330, alignment: .trailing)
        Text("Ln \(m.line)").monospacedDigit()
        Text("UTF-8")
        Text(m.path.hasSuffix(".kt") ? "Kotlin" : "Text")
      }.padding(.horizontal, 12).font(.system(size: 11.5)).foregroundStyle(Color.muted).frame(
        height: 27)
    }.background(Color.chrome).foregroundStyle(Color(rgb: 0xDFE1E5)).frame(
      minWidth: 870, minHeight: 560
    )
    .onChange(of: m.mode) {
      m.rows = []
      m.filter()
    }
  }
}
@MainActor final class ProjectWindow: NSWindow {
  let model = Workspace()
  let canvas = ZoomCanvas()
  private weak var pressedTab: FileTabHitView?

  private weak var resizingGit: GitDividerView?
  private weak var pressedHeader: HeaderHitView?
  private var pressedRowPath: String?

  private func containsClick(_ view: NSView, _ event: NSEvent) -> Bool {
    view.window === self && !view.isHiddenOrHasHiddenAncestor &&
      view.bounds.intersection(view.visibleRect).contains(view.convert(event.locationInWindow, from: nil))
  }

  override func sendEvent(_ event: NSEvent) {
    // SwiftUI's scroll document can intercept hits after a scaled tab changes position.
    switch event.type {
    case .keyDown where event.keyCode == 53 &&
      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty &&
      model.picker == nil && attachedSheet == nil &&
      (model.patch != nil || !model.preview.isEmpty) &&
      (firstResponder as? NSTextView)?.hasMarkedText() != true:
      model.closeTab()
      return
    case .keyDown where event.keyCode == 125 && model.changeListFocused &&
      event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command &&
      model.picker == nil && attachedSheet == nil && firstResponder === self &&
      !model.changeSelection.paths.isEmpty:
      model.changeListFocused = false
      model.openSelectedChanges()
      return
    case .leftMouseDown:
      model.changeListFocused = false
      resizingGit = nil
      pressedTab = nil
      pressedRowPath = nil
      pressedHeader = nil
      if model.picker == nil, attachedSheet == nil,
        let divider = model.gitDivider, containsClick(divider, event) {
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        resizingGit = divider
        divider.begin(event)
        return
      }
      if model.picker == nil, attachedSheet == nil,
        let control = model.headerViews.allObjects.first(where: { containsClick($0, event) }) {
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        control.clickCount = event.clickCount
        control.modifiers = event.modifierFlags
        pressedHeader = control
        return
      }
      if model.picker == nil, attachedSheet == nil,
        let tab = model.fileTabViews.allObjects.first(where: {
          containsClick($0, event)
        }) {
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        pressedTab = tab
        tab.mouseDown(with: event)
        return
      }
      if model.picker == nil, attachedSheet == nil,
        let row = model.projectRows.allObjects.first(where: { containsClick($0, event) }) {
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        pressedRowPath = row.path
        return
      }
    case .leftMouseDragged:
      if let resizingGit { resizingGit.resize(event); return }
      if pressedHeader != nil || pressedRowPath != nil { return }
      if let pressedTab { pressedTab.mouseDragged(with: event); return }
    case .leftMouseUp:
      if let divider = resizingGit {
        resizingGit = nil
        divider.resize(event)
        return
      }
      if let control = pressedHeader {
        pressedHeader = nil
        if model.picker == nil, attachedSheet == nil, containsClick(control, event) {
          control.action?(control)
        }
        return
      }
      if let path = pressedRowPath {
        pressedRowPath = nil
        if model.picker == nil, attachedSheet == nil {
          model.projectRows.allObjects.first { $0.path == path && containsClick($0, event) }?.activate?()
        }
        return
      }
      if let tab = pressedTab {
        pressedTab = nil
        tab.mouseUp(with: event)
        return
      }
    default: break
    }
    super.sendEvent(event)
  }

  override func newWindowForTab(_ sender: Any?) { model.choose() }

  func finish() {
    model.persist()
    model.picker?.close()
    model.stopKotlin()
    model.lintTask?.interrupt()
  }
}

@MainActor final class App: NSObject, NSApplicationDelegate {
  private var windows = [ProjectWindow]()
  private var terminating = false
  private var active: ProjectWindow? {
    (NSApp.keyWindow as? ProjectWindow) ?? (NSApp.mainWindow as? ProjectWindow)
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    let bar = NSMenu()
    func menu(_ name: String, _ commands: [(String, String, Selector)]) {
      let sub = NSMenu(title: name)
      bar.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      for (title, key, action) in commands {
        let item = sub.addItem(withTitle: title, action: action, keyEquivalent: key.lowercased())
        if key != key.lowercased() || name == "Window" && !key.isEmpty { item.keyEquivalentModifierMask = [.command, .shift] }
        if action == #selector(command(_:)) { item.target = self }
      }
    }
    menu("StupidJ", [("Quit StupidJ", "q", #selector(NSApplication.terminate(_:)))])
    let run = #selector(command(_:))
    menu(
      "File",
      [
        ("Open Project", "", run), ("Save", "s", run), ("Close Tab", "w", run),
        ("Refresh", "r", run),
      ])
    menu(
      "Edit",
      [
        ("Undo", "z", Selector(("undo:"))), ("Redo", "Z", Selector(("redo:"))),
        ("Cut", "x", #selector(NSText.cut(_:))), ("Copy", "c", #selector(NSText.copy(_:))),
        ("Paste", "v", #selector(NSText.paste(_:))),
        ("Select All", "a", #selector(NSText.selectAll(_:))),
      ])
    menu(
      "Navigate",
      [
        ("Find File", "O", run), ("Quick Open", "p", run), ("Search Project", "F", run),
        ("Definition or Usages", "b", run), ("Toggle Kotlin LSP", "k", run),
        ("Back", "[", run), ("Forward", "]", run),
      ])
    menu("Window", [
      ("Close Project", "W", run), ("Previous Project", "[", run),
      ("Next Project", "]", run), ("Merge All Windows", "", #selector(NSWindow.mergeAllWindows(_:))),
    ])
    menu("View", [
      ("Project", "1", run), ("Commit", "2", run), ("Git", "9", run),
      ("Zoom Out", "-", run), ("Zoom In", "=", run), ("Actual Size", "0", run),
    ])
    NSApp.mainMenu = bar
    NSApp.appearance = NSAppearance(named: .darkAqua)
    NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) {
      [weak self] event in
      guard let self, let window = event.window as? ProjectWindow, window === self.active, window.attachedSheet == nil,
        event.buttonNumber == 3 || event.buttonNumber == 4 else { return event }
      if event.type == .otherMouseDown {
        window.model.picker?.close()
        window.model.navigate(event.buttonNumber == 3)
      }
      return nil
    }
    let defaults = UserDefaults.standard
    if let arg = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("/") }) {
      openProject(arg)
    } else {
      let paths = defaults.stringArray(forKey: "projects") ?? [defaults.string(forKey: "last")].compactMap { $0 }
      for path in paths where FileManager.default.fileExists(atPath: path) {
        openProject(path, from: windows.last?.model)
      }
      if let path = defaults.string(forKey: "activeProject") { find(path)?.makeKeyAndOrderFront(nil) }
    }
    if windows.isEmpty { createWindow(after: nil).makeKeyAndOrderFront(nil) }
    NSApp.activate(ignoringOtherApps: true)
  }

  private func find(_ path: String) -> ProjectWindow? {
    let root = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    return windows.first { $0.model.root == root }
  }

  func switchTree(_ path: String, in model: Workspace) {
    if let existing = find(path) { existing.makeKeyAndOrderFront(nil) }
    else { model.load(path) }
  }

  func openProject(_ path: String, from source: Workspace? = nil) {
    var folder = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    while folder.path != "/" && !FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) {
      folder.deleteLastPathComponent()
    }
    let path = folder.path == "/" ? path : folder.path
    if let existing = find(path) {
      existing.makeKeyAndOrderFront(nil)
      return
    }
    let parent = windows.first { $0.model === source }
    let window = parent.flatMap { $0.model.root.isEmpty ? $0 : nil } ?? createWindow(after: parent)
    window.makeKeyAndOrderFront(nil)
    window.model.load(path)
  }

  func updateTitle(_ model: Workspace) {
    guard let window = windows.first(where: { $0.model === model }) else { return }
    window.title = URL(fileURLWithPath: model.root).lastPathComponent
    window.tab.toolTip = model.root
  }

  private func createWindow(after parent: ProjectWindow?) -> ProjectWindow {
    let window = ProjectWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    window.title = "StupidJ"
    windows.append(window)
    let model = window.model, canvas = window.canvas
    model.projects = self
    window.tabbingIdentifier = "NanoProjects"
    window.tabbingMode = .preferred
    window.titlebarAppearsTransparent = true
    window.backgroundColor = NSColor(rgb: 0x2B2D30)
    if parent == nil { window.setFrameAutosaveName("NanoWorkspace") }
    window.isReleasedWhenClosed = false
    window.delegate = model
    let host = NSHostingView(rootView: WorkspaceView(m: model))
    host.sizingOptions = []
    canvas.addSubview(host)
    // Keep AppKit window and native tab coordinates in unscaled points.
    let container = NSView(frame: window.contentLayoutRect)
    window.contentView = container
    canvas.frame = container.bounds
    canvas.autoresizingMask = [.width, .height]
    container.addSubview(canvas)
    canvas.applyZoom(UserDefaults.standard.integer(forKey: "uiZoomSteps"))
    if let parent { parent.addTabbedWindow(window, ordered: .above) }
    else { window.center() }
    return window
  }


  func closed(_ model: Workspace) {
    guard !terminating else { return }
    guard let index = windows.firstIndex(where: { $0.model === model }) else { return }
    windows.remove(at: index).finish()
    if windows.isEmpty {
      UserDefaults.standard.set([], forKey: "projects")
    }
  }
  @objc func command(_ item: NSMenuItem) {
    guard let window = active else { return }
    let model = window.model, canvas = window.canvas
    if item.keyEquivalentModifierMask.contains(.shift) {
      switch item.keyEquivalent {
      case "[": window.selectPreviousTab(nil); return
      case "]": window.selectNextTab(nil); return
      case "w": window.performClose(nil); return
      default: break
      }
    }
    switch item.keyEquivalent {
    case "-", "=", "0":
      let steps = item.keyEquivalent == "0" ? 0 : canvas.steps + (item.keyEquivalent == "=" ? 1 : -1)
      canvas.applyZoom(steps)
      UserDefaults.standard.set(canvas.steps, forKey: "uiZoomSteps")
    case "": model.choose()
    case "1": model.toggleSidebar(.files)
    case "2": if !model.root.isEmpty { model.toggleSidebar(.commit) }
    case "9": if !model.root.isEmpty { model.gitVisible.toggle() }
    case "o", "p": model.present(.files)
    case "f":
      let selected = (model.editor.string as NSString).substring(with: model.editor.selectedRange())
      model.present(
        .search, term: selected.contains("\n") || selected.utf8.count > 512 ? "" : selected)
    case "s": model.save()
    case "w": model.closeTab()
    case "r": if !model.root.isEmpty { model.load(model.root) }
    case "b": model.jump()
    case "k": model.toggleKotlin()
    case "[": model.navigate(true)
    case "]": model.navigate(false)
    default: break
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !windows.contains(where: { $0.model.busy }) else { return .terminateCancel }
    let selected = active
    for window in windows where window.model.hasDrafts {
      window.makeKeyAndOrderFront(nil)
      guard window.model.canLeave(quitting: true) else { return .terminateCancel }
    }
    terminating = true
    var paths = [String]()
    for window in windows {
      for tab in window.tabbedWindows ?? [window] {
        guard let project = tab as? ProjectWindow else { continue }
        let path = project.model.root
        if !path.isEmpty && !paths.contains(path) { paths.append(path) }
      }
      window.finish()
    }
    UserDefaults.standard.set(paths, forKey: "projects")
    UserDefaults.standard.set(selected?.model.root, forKey: "activeProject")
    return .terminateNow
  }
}
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(.regular)
  app.run()
}
