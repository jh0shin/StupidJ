import SwiftUI

struct ChangeSelection {
  var source = ""
  var paths = [String]()
  var anchor: String?

  mutating func select(_ path: String, in order: [String], source: String, hit: HeaderHitView) {
    if self.source != source { self = ChangeSelection(source: source) }
    let flags = hit.modifiers
    var selected = flags.contains(.command) ? Set(paths) : []
    if flags.contains(.shift), let anchor, let a = order.firstIndex(of: anchor),
      let b = order.firstIndex(of: path) {
      selected.formUnion(order[min(a,b)...max(a,b)])
    } else {
      anchor = path
      if hit.clickCount == 2 || !selected.contains(path) { selected.insert(path) }
      else { selected.remove(path) }
    }
    paths = order.filter(selected.contains)
  }
}

extension View {
  @MainActor func changeRow(_ m: Workspace, path: String, order: [String], source: String,
                            compare: @escaping () -> Void) -> some View {
    background(m.changeSelection.source == source && m.changeSelection.paths.contains(path)
      ? Color.selectedRow : .clear)
      .background(HeaderInput(model: m, title: path) { hit in
        hit.window?.makeFirstResponder(nil)
        m.changeSelection.select(path, in: order, source: source, hit: hit)
        m.changeListFocused = true
        if hit.clickCount == 2 { compare() }
      })
      .allowsHitTesting(false)
  }
}

extension Workspace {
  func openSelectedChanges() {
    let files = changeSelection.paths.filter {
      guard let url = fileURL($0), let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        attrs.isRegularFile == true, (attrs.fileSize ?? 0) < 4_000_000,
        let data = try? Data(contentsOf: url), !data.contains(0) else { return false }
      return String(data: data, encoding: .utf8) != nil
    }
    let skipped = changeSelection.paths.count - files.count
    guard let last = files.last else { status = "No readable files in this worktree"; return }
    if let draft = unsavedPath, files.contains(draft) {
      request += 1
      patch = nil
      editor.window?.makeFirstResponder(editor)
    } else {
      open(Hit(path: last))
    }
    for file in files where !session.tabs.contains(file) { session.tabs.append(file) }

    if skipped > 0 { status = "Skipped \(skipped) unavailable or unsupported file(s)" }
    persist()
  }
}
