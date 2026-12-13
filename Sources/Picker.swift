import AppKit

final class PickerPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

final class PickerTitle: NSView {
  override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

final class PickerResizeHandle: NSView {
  var horizontal = 0
  var vertical = 0
  var resize: ((Int, Int, NSRect, NSPoint) -> Void)?
  private var start = NSPoint.zero
  private var initial = NSRect.zero
  override func resetCursorRects() {
    let cursor: NSCursor = horizontal == 0 ? .resizeUpDown : vertical == 0 ? .resizeLeftRight : .crosshair
    addCursorRect(bounds, cursor: cursor)
  }
  override func mouseDown(with event: NSEvent) {
    start = NSEvent.mouseLocation
    initial = window?.frame ?? .zero
  }
  override func mouseDragged(with event: NSEvent) {
    let point = NSEvent.mouseLocation
    resize?(horizontal, vertical, initial, NSPoint(x: point.x - start.x, y: point.y - start.y))
  }
}

@MainActor
final class QuickPicker: NSViewController, NSTextFieldDelegate, NSTableViewDataSource,
  NSTableViewDelegate
{
  weak var workspace: Workspace?
  var monitor: Any?
  var panel: PickerPanel?
  let context = (0..<11).map { _ in NSTextField(labelWithString: "") }
  var previewTask: Task<Void, Never>?
  var compact: Bool { mode == .search || mode == .usages }

  func close() {
    previewTask?.cancel()
    pending?.cancel()
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    if let panel {
      panel.parent?.removeChildWindow(panel)
      panel.orderOut(nil)
      self.panel = nil
    }
    workspace?.editor.window?.makeKeyAndOrderFront(nil)
    workspace?.editor.window?.makeFirstResponder(workspace?.editor)
    workspace?.picker = nil
  }
  let input = NSTextField()
  let table = NSTableView()
  let caption = NSTextField(labelWithString: "")
  let footer = NSTextField(labelWithString: "")
  var filenameWidth: CGFloat = 180
  let mode: Mode
  let symbols: [Hit]
  var results = [Hit]()
  var serial = 0
  var pending: Task<Void, Never>?
  var submitted = false

  init(_ workspace: Workspace, mode: Mode, symbols: [Hit]) {
    self.workspace = workspace
    self.mode = mode
    self.symbols = symbols
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func loadView() {
    let canvas = (workspace?.editor.window as? ProjectWindow)?.canvas
    let screen = canvas?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let availableWidth = screen.width / scale
    let availableHeight = screen.height / scale
    let defaultHeight: CGFloat = mode == .symbols ? 96 + CGFloat(min(6, symbols.count)) * 48 : mode == .usages ? max(160, min(400, 112 + CGFloat(symbols.count) * 26)) : 600
    let defaults = UserDefaults.standard
    let savedWidth = defaults.double(forKey: "pickerWidth.\(mode.rawValue)")
    let savedHeight = defaults.double(forKey: "pickerHeight.\(mode.rawValue)")
    let width = min(availableWidth, savedWidth > 0 ? savedWidth : (mode == .files ? 920 : compact ? 820 : 600))
    let panelHeight = min(availableHeight, savedHeight > 0 ? max(minHeight, savedHeight) : (mode == .search ? 660 : defaultHeight))
    view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: panelHeight))
    caption.frame = NSRect(x: 14, y: panelHeight - 26, width: width - 30, height: 18)
    caption.autoresizingMask = [.width, .minYMargin]
    caption.font = .systemFont(ofSize: 12, weight: .semibold)
    caption.textColor = .secondaryLabelColor
    input.frame = NSRect(x: 14, y: panelHeight - 62, width: width - 28, height: 29)
    input.autoresizingMask = [.width, .minYMargin]
    input.placeholderString =
      mode == .files
      ? "File name or path" : mode == .search ? "Find in project" : mode == .usages ? "Filter usages" : "Filter declarations"
    input.font = .systemFont(ofSize: 16)
    input.bezelStyle = .roundedBezel
    input.delegate = self
    let bottom: CGFloat = mode == .search ? 242 : 32
    if mode == .search {
      for (i, label) in context.enumerated() {
        label.frame = NSRect(x: 12, y: 26 + CGFloat(10 - i) * 19, width: width - 24, height: 19)
        label.autoresizingMask = [.width]
        label.lineBreakMode = .byTruncatingTail
        label.drawsBackground = true
        label.backgroundColor = .textBackgroundColor
        view.addSubview(label)
      }
    }
    let scroll = NSScrollView(frame: NSRect(x: 8, y: bottom, width: width - 16,
                                           height: panelHeight - 72 - bottom))
    scroll.autoresizingMask = [.width, .height]
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    let column = NSTableColumn(identifier: .init("hit"))
    column.width = width - 38
    table.addTableColumn(column)
    table.headerView = nil
    table.backgroundColor = .clear
    table.rowHeight = mode == .files || mode == .usages ? 24 : compact ? 26 : 46
    table.intercellSpacing = NSSize(width: 0, height: 1)
    table.dataSource = self
    table.delegate = self
    table.target = self
    if mode == .search {
      table.doubleAction = #selector(clickRow)
    } else {
      table.action = #selector(clickRow)
    }
    scroll.documentView = table
    let help = NSTextField(labelWithString: "↑ ↓  Navigate      ↩  Open      esc  Close")
    if mode == .search {
      help.stringValue = "↑ ↓  Preview      ↩  or double-click to open      esc  Close"
    }
    help.font = .systemFont(ofSize: 11)
    help.textColor = .secondaryLabelColor
    help.frame = NSRect(x: 16, y: 5, width: 550, height: 16)
    if mode == .files || mode == .usages {
      footer.frame = NSRect(x: 16, y: 8, width: width - 32, height: 18)
      footer.autoresizingMask = [.width]
      footer.font = .systemFont(ofSize: 12)
      footer.textColor = .secondaryLabelColor
      footer.lineBreakMode = .byTruncatingMiddle
      view.addSubview(footer)
    } else { view.addSubview(help) }
    for child in [caption, input, scroll] { view.addSubview(child) }
    let title = PickerTitle(frame: NSRect(x: 6, y: panelHeight - 31, width: width - 12, height: 25))
    title.autoresizingMask = [.width, .minYMargin]
    view.addSubview(title)
    for x in -1...1 {
      for y in -1...1 where x != 0 || y != 0 {
        let corner = x != 0 && y != 0
        let thickness: CGFloat = corner ? 13 : 6
        let handle = PickerResizeHandle(frame: NSRect(
          x: x > 0 ? width - thickness : x == 0 ? 13 : 0,
          y: y > 0 ? panelHeight - thickness : y == 0 ? 13 : 0,
          width: x == 0 ? width - 26 : thickness,
          height: y == 0 ? panelHeight - 26 : thickness))
        handle.horizontal = x
        handle.vertical = y
        if x == 0 { handle.autoresizingMask.insert(.width) }
        if y == 0 { handle.autoresizingMask.insert(.height) }
        if x > 0 { handle.autoresizingMask.insert(.minXMargin) }
        if y > 0 { handle.autoresizingMask.insert(.minYMargin) }
        handle.resize = { [weak self] in self?.resize($0, $1, from: $2, by: $3) }
        view.addSubview(handle)
      }
    }
  }

  var scale: CGFloat { (workspace?.editor.window as? ProjectWindow)?.canvas.scale ?? 1 }
  var minHeight: CGFloat { mode == .search ? 350 : 140 }
  var preferredSize = NSSize.zero

  func applyZoom() {
    guard let panel, let screen = panel.screen?.visibleFrame else { return }
    let width = min(screen.width, preferredSize.width * scale)
    let height = min(screen.height, preferredSize.height * scale)
    let x = max(screen.minX, min(panel.frame.minX, screen.maxX - width))
    let y = max(screen.minY, min(panel.frame.maxY - height, screen.maxY - height))
    layoutPanel(NSRect(x: x, y: y, width: width, height: height))
  }

  private func layoutPanel(_ frame: NSRect) {
    guard let panel, let container = panel.contentView else { return }
    panel.setFrame(frame, display: false)
    container.bounds = NSRect(x: 0, y: 0, width: container.frame.width / scale,
                              height: container.frame.height / scale)
    view.frame = container.bounds
    let width = view.bounds.width - 38
    if table.tableColumns.first?.width != width {
      table.tableColumns.first?.width = width
      table.reloadData()
    }
    panel.displayIfNeeded()
  }

  func resize(_ x: Int, _ y: Int, from old: NSRect, by delta: NSPoint) {
    guard let screen = panel?.screen?.visibleFrame else { return }
    var frame = old
    if x != 0 {
      let limit = x < 0 ? old.maxX - screen.minX : screen.maxX - old.minX
      frame.size.width = min(limit, max(360 * scale, old.width + CGFloat(x) * delta.x))
      if x < 0 { frame.origin.x = old.maxX - frame.width }
      preferredSize.width = frame.width / scale
    }
    if y != 0 {
      let limit = y < 0 ? old.maxY - screen.minY : screen.maxY - old.minY
      frame.size.height = min(limit, max(minHeight * scale, old.height + CGFloat(y) * delta.y))
      if y < 0 { frame.origin.y = old.maxY - frame.height }
      preferredSize.height = frame.height / scale
    }
    layoutPanel(frame)
    UserDefaults.standard.set(preferredSize.width, forKey: "pickerWidth.\(mode.rawValue)")
    UserDefaults.standard.set(preferredSize.height, forKey: "pickerHeight.\(mode.rawValue)")
  }
  override func viewDidAppear() {
    super.viewDidAppear()
    view.window?.makeFirstResponder(input)
    input.selectText(nil)
  }
  func formattedCode(_ text: String) -> NSAttributedString {
    let result = NSMutableAttributedString(string: text, attributes: [
      .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
      .foregroundColor: NSColor.labelColor,
    ])
    let patterns: [(String, NSColor)] = [
      (#"\b(class|fun|val|var|return|if|else|when|try|catch|throw|true|false|null|this|new)\b"#, NSColor(rgb: 0xCF8E6D)),
      (#"\b[0-9]+(?:\.[0-9]+)?\b"#, NSColor(rgb: 0x2AACB8)),
      (#"\b[A-Za-z_][A-Za-z_0-9]*(?=\s*\()"#, NSColor(rgb: 0x56A8F5)),
      (#"\"(?:\\.|[^\"\\])*\""#, NSColor(rgb: 0x6AAB73)),
      (#"//.*"#, NSColor(rgb: 0x7A7E85)),
    ]
    let range = NSRange(location: 0, length: (text as NSString).length)
    for (pattern, color) in patterns {
      guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
      for match in regex.matches(in: text, range: range) {
        result.addAttribute(.foregroundColor, value: color, range: match.range)
      }
    }
    return result
  }
  func numberOfRows(in tableView: NSTableView) -> Int { results.count }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    let hit = results[row]
    let cell = NSTableCellView()
    if mode == .files || mode == .usages {
      let icon = NSImageView(frame: NSRect(x: 6, y: 4, width: 16, height: 16))
      icon.image = NSImage(systemSymbolName: hit.path.hasSuffix(".kt") || hit.path.hasSuffix(".kts") ? "curlybraces" : "doc.text", accessibilityDescription: nil)
      icon.contentTintColor = NSColor(rgb: 0x7898F7)
      cell.addSubview(icon)
      func label(_ text: String, _ x: CGFloat, _ width: CGFloat, color: NSColor, mono: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = NSRect(x: x, y: 2, width: width, height: 20)
        field.font = mono ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13, weight: .medium)
        field.textColor = color
        field.lineBreakMode = .byTruncatingMiddle
        return field
      }
      let nameWidth = min(filenameWidth, max(85, (column?.width ?? 600) * 0.4))
      cell.addSubview(label(hit.file, 28, nameWidth, color: .labelColor))
      if mode == .usages {
        let lineX = 34 + nameWidth
        let codeX = lineX + 44
        cell.addSubview(label(hit.line.map(String.init) ?? "", lineX, 40, color: .secondaryLabelColor))
        let code = label(hit.title, codeX, max(40, (column?.width ?? 780) - codeX - 8), color: .labelColor, mono: true)
        code.attributedStringValue = formattedCode(hit.title)
        cell.addSubview(code)
      } else {
        let directory = (hit.path as NSString).deletingLastPathComponent
        let pathX = 34 + nameWidth
        cell.addSubview(label(directory, pathX, max(40, (column?.width ?? 880) - pathX - 8), color: .secondaryLabelColor))
      }
      cell.toolTip = hit.path + (hit.line.map { ":\($0)" } ?? "") + "\n" + hit.title
      return cell
    }
    let primary = NSTextField(labelWithString: mode == .files ? hit.file : hit.title)
    primary.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
    primary.frame = NSRect(x: 8, y: 23, width: (column?.width ?? 560) - 16, height: 19)
    primary.lineBreakMode = .byTruncatingTail
    let secondary = NSTextField(labelWithString: hit.path + (hit.line.map { ":\($0)" } ?? ""))
    secondary.frame = NSRect(x: 8, y: 3, width: (column?.width ?? 560) - 16, height: 17)
    secondary.font = .systemFont(ofSize: 12)
    secondary.textColor = .secondaryLabelColor
    secondary.lineBreakMode = .byTruncatingMiddle
    if compact {
      primary.frame = NSRect(x: 8, y: 3, width: (column?.width ?? 780) * 0.57 - 12, height: 19)
      secondary.frame = NSRect(x: (column?.width ?? 780) * 0.57, y: 4, width: (column?.width ?? 780) * 0.43 - 8, height: 18)
      secondary.alignment = .right
      secondary.lineBreakMode = .byTruncatingHead
      if mode == .usages {
        secondary.stringValue = hit.file + (hit.line.map { ":\($0)" } ?? "")
      }
    }
    cell.addSubview(primary)
    cell.addSubview(secondary)
    cell.toolTip = hit.title + "\n" + hit.path
    return cell
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    updatePreview()
    if results.indices.contains(table.selectedRow) { footer.stringValue = results[table.selectedRow].path }
    else { footer.stringValue = "" }
  }

  func updatePreview() {
    guard mode == .search else { return }
    previewTask?.cancel()
    for label in context {
      label.stringValue = ""
      label.backgroundColor = .textBackgroundColor
    }
    guard results.indices.contains(table.selectedRow) else { return }
    let hit = results[table.selectedRow]
    guard let url = workspace?.fileURL(hit.path), let line = hit.line else { return }
    previewTask = Task { [weak self] in
      let rows = await Task.detached(priority: .userInitiated) {
        searchContext(url, line: line)
      }.value
      guard !Task.isCancelled, let self else { return }
      if rows.isEmpty { context[0].stringValue = "Preview unavailable" }
      for (label, (number, text)) in zip(context, rows) {
        let active = number == line
        let prefix = String(format: "%6d  ", number)
        let row = NSMutableAttributedString(string: prefix + text, attributes: [
          .font: NSFont.monospacedSystemFont(ofSize: 12, weight: active ? .semibold : .regular),
          .foregroundColor: NSColor.labelColor,
        ])
        label.backgroundColor = active ? NSColor(rgb: 0x214283) : .textBackgroundColor
        row.addAttribute(.foregroundColor, value: active ? NSColor.white : NSColor.secondaryLabelColor,
                         range: NSRange(location: 0, length: prefix.utf16.count))
        label.attributedStringValue = row
      }
    }
  }

  func select(_ row: Int) {
    guard !results.isEmpty else { return }
    let i = min(results.count - 1, max(0, row))
    table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
    table.scrollRowToVisible(i)
  }
  @objc func clickRow() {
    if table.clickedRow >= 0 { accept(table.clickedRow) }
  }
  func accept(_ i: Int) {
    guard results.indices.contains(i) else { return }
    let hit = results[i]
    close()
    workspace?.open(hit)
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveDown(_:)): select(table.selectedRow + 1)
    case #selector(NSResponder.moveUp(_:)): select(table.selectedRow - 1)
    case #selector(NSResponder.insertNewline(_:)):
      if results.isEmpty { submitted = true } else { accept(table.selectedRow) }
    case #selector(NSResponder.cancelOperation(_:)): close()
    default: return false
    }
    return true
  }
  func controlTextDidChange(_ obj: Notification) { update() }
  func display(_ hits: [Hit], _ label: String) {
    results = hits
    if mode == .files || mode == .usages {
      let font = NSFont.systemFont(ofSize: 13, weight: .medium)
      filenameWidth = min(280, max(85, hits.prefix(200).map {
        ($0.file as NSString).size(withAttributes: [.font: font]).width
      }.max() ?? 85))
    }
    caption.stringValue = label
    table.deselectAll(nil)
    table.reloadData()
    if hits.isEmpty { updatePreview() }
    select(0)
    if submitted && !hits.isEmpty { accept(0) }
  }
  func update() {
    guard let workspace else { return }
    pending?.cancel()
    serial += 1
    submitted = false
    let id = serial
    let term = input.stringValue
    if mode == .search {
      display([], term.isEmpty ? "Find in Project · \(workspace.branch)" : "Searching…")
      guard !term.isEmpty else { return }
      pending = Task { [weak self] in
        try? await Task.sleep(nanoseconds: 160_000_000)
        guard !Task.isCancelled, let self, view.window != nil else { return }
        workspace.call(["search", term]) { [weak self] reply in
          guard let self, id == serial, view.window != nil else { return }
          let hits = reply.hits ?? []
          display(
            hits,
            "Find in Project · \(hits.count == 200 ? "First 200" : String(hits.count)) matches · \(workspace.branch)"
          )
        }
      }
    } else if mode == .symbols || mode == .usages {
      let hits = symbols.filter {
        term.isEmpty || ($0.title + " " + $0.path).localizedCaseInsensitiveContains(term)
      }
      display(hits, mode == .usages ? "Usages · \(hits.count) candidates" : "Choose Declaration · \(hits.count) candidates")
    } else {
      let key = term.lowercased()
      let words = key.split(separator: " ")
      var groups = Array(repeating: [Hit](), count: 4)
      for path in workspace.info.files ?? [] {
        let lower = path.lowercased()
        guard words.allSatisfy({ lower.contains($0) }) else { continue }
        let file = lower.split(separator: "/").last ?? ""
        let rank =
          file == key || file.split(separator: ".").first.map(String.init) == key
          ? 0 : file.hasPrefix(key) ? 1 : file.contains(key) ? 2 : 3
        groups[rank].append(Hit(path: path))
      }
      let hits = groups.flatMap { $0 }
      display(hits, "Go to File · \(hits.count) files")
    }
  }
}

extension Workspace {
  func present(_ kind: Mode, term: String = "", hits: [Hit] = []) {
    guard !root.isEmpty else {
      choose()
      return
    }
    request += 1
    picker?.close()
    guard let window = editor.window as? ProjectWindow else { return }
    let host = window.canvas
    let controller = QuickPicker(self, mode: kind, symbols: hits)
    picker = controller
    let box = controller.view
    box.wantsLayer = true
    box.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    box.layer?.cornerRadius = 12
    box.layer?.borderWidth = 1
    box.layer?.borderColor = NSColor.separatorColor.cgColor
    controller.preferredSize = box.frame.size
    let width = box.frame.width * controller.scale
    let height = box.frame.height * controller.scale
    let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
    let center = window.convertPoint(toScreen: host.convert(NSPoint(x: host.bounds.midX, y: host.bounds.maxY), to: nil))
    var origin = NSPoint(x: center.x - width / 2, y: center.y - height - 55)
    if kind == .symbols || kind == .usages {
      let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
      origin = NSPoint(x: caret.minX - 32, y: caret.minY - height - 4)
      if origin.y < screen.minY { origin.y = caret.maxY + 4 }
    }
    origin.x = max(screen.minX, min(origin.x, screen.maxX - width))
    origin.y = max(screen.minY, min(origin.y, screen.maxY - height))
    let panel = PickerPanel(contentRect: NSRect(origin: origin, size: NSSize(width: width, height: height)),
                            styleMask: [.borderless], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    let container = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
    container.autoresizesSubviews = false
    container.bounds = box.bounds
    container.addSubview(box)
    panel.contentView = container
    controller.panel = panel
    window.addChildWindow(panel, ordered: .above)
    panel.makeKeyAndOrderFront(nil)
    controller.monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown, .keyDown,
    ]) { [weak controller, weak panel] event in
      guard let controller, let panel else { return event }
      if event.type == .keyDown {
        if kind == .search, event.keyCode == 36 || event.keyCode == 76,
          panel.firstResponder === controller.table {
          controller.accept(controller.table.selectedRow)
          return nil
        }
        if event.keyCode == 53 {
          controller.close()
          return nil
        }
      } else if event.window !== panel {
        controller.close()
      }
      return event
    }
    controller.input.stringValue = term
    controller.update()
    panel.makeFirstResponder(controller.input)
    controller.input.selectText(nil)
  }
}
