import AppKit
import SwiftUI

extension NSColor {
  convenience init(rgb: Int) {
    self.init(
      srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
}
extension Color {
  init(rgb: Int) { self.init(nsColor: NSColor(rgb: rgb)) }
  static let chrome = Color(rgb: 0x2B2D30)
  static let canvas = Color(rgb: 0x1E1F22)
  static let dividerLine = Color(rgb: 0x393B40)
  static let muted = Color(rgb: 0xA8ADBD)
  static let highlight = Color(rgb: 0x548AF7)
  static let selectedRow = Color(rgb: 0x2E436E)
}

final class CodeTextView: NSTextView {
  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard isEditable, let layout = layoutManager, textContainer != nil else { return }
    let pos = selectedRange().location
    guard pos < (string as NSString).length else { return }
    let index = layout.glyphIndexForCharacter(at: pos)
    let box = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: nil)
    let band = NSRect(
      x: 0, y: box.minY + textContainerOrigin.y, width: bounds.width, height: box.height)
    NSColor(rgb: 0x26282E).setFill()
    if band.intersects(rect) { band.intersection(rect).fill() }
  }
}

struct FileBadge: View {
  let file: String
  var body: some View {
    switch (file as NSString).pathExtension {
    case "kt", "kts":
      Text("K").font(.system(size: 13, weight: .black, design: .rounded))
        .foregroundStyle(
          LinearGradient(
            colors: [Color(rgb: 0xF092EF), Color(rgb: 0x916DFF)], startPoint: .topLeading,
            endPoint: .bottomTrailing))
    case "java": Image(systemName: "cup.and.saucer").foregroundStyle(.orange)
    case "gradle": Image(systemName: "hammer.fill").foregroundStyle(.mint)
    case "md": Image(systemName: "text.alignleft").foregroundStyle(.cyan)
    case "yml", "yaml", "properties", "xml", "json":
      Image(systemName: "curlybraces").foregroundStyle(.orange)
    default: Image(systemName: "doc").foregroundStyle(Color.muted)
    }
  }
}

struct ProjectNode: Identifiable {
  let id: String
  let title: String
  let depth: Int
  let folder: Bool
}

@MainActor final class ProjectTree: ObservableObject {
  private var children = [String: Set<String>]()
  private var expanded = Set<String>()
  var clickedFile: String?
  private(set) var rowWidth: CGFloat = 0
  @Published var rows = [ProjectNode]()
  func rebuild(_ paths: [String], selected: String) {
    children.removeAll(keepingCapacity: true)
    for path in paths {
      var prefix = ""
      for part in path.split(separator: "/") {
        let next = prefix.isEmpty ? String(part) : prefix + "/" + part
        children[prefix, default: []].insert(next)
        prefix = next
      }
    }
    expanded = [""]
    reveal(selected)
  }
  func reveal(_ path: String) {
    var parent = path
    while !parent.isEmpty {
      parent = (parent as NSString).deletingLastPathComponent
      expanded.insert(parent)
    }
    refresh()
  }
  func isOpen(_ id: String) -> Bool { expanded.contains(id) }
  func toggle(_ id: String) {
    if !expanded.insert(id).inserted { expanded.remove(id) }
    refresh()
  }
  func collapse() {
    expanded = [""]
    refresh()
  }
  private func refresh() {
    var list = [ProjectNode]()
    func walk(_ folder: String, _ depth: Int) {
      guard expanded.contains(folder), let items = children[folder] else { return }
      for entry in items.sorted(by: { a, b in
        let x = children[a] != nil
        let y = children[b] != nil
        return x == y ? a.localizedStandardCompare(b) == .orderedAscending : x
      }) {
        var id = entry
        var title = (id as NSString).lastPathComponent
        while let nested = children[id], nested.count == 1, let single = nested.first,
          children[single] != nil
        {
          id = single
          title += "." + (single as NSString).lastPathComponent
        }
        let directory = children[id] != nil
        list.append(ProjectNode(id: id, title: title, depth: depth, folder: directory))
        if directory { walk(id, depth + 1) }
      }
    }
    walk("", 0)
    let font = NSFont.systemFont(ofSize: 13)
    rowWidth = list.reduce(CGFloat.zero) { width, node in
      let title = (node.title as NSString).size(withAttributes: [.font: font]).width
      // Disclosure slot, icon, gaps and row padding occupy 45 points.
      return max(width, CGFloat(node.depth) * 13 + 45 + ceil(title))
    }
    rows = list
  }
}

final class ProjectRowView: NSView {
  var path = ""
  var activate: (() -> Void)?
}

private struct ProjectRowInput: NSViewRepresentable {
  let model: Workspace
  let path: String
  let activate: () -> Void

  func makeNSView(context: Context) -> ProjectRowView {
    let view = ProjectRowView()
    model.projectRows.add(view)
    return view
  }

  func updateNSView(_ view: ProjectRowView, context: Context) {
    view.path = path
    view.activate = activate
  }
}

struct ProjectBrowser: View {
  @ObservedObject var m: Workspace
  @StateObject private var tree = ProjectTree()
  var body: some View {
    ScrollViewReader { reader in
      GeometryReader { viewport in
        ScrollView([.horizontal, .vertical]) {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(tree.rows) { node in
              let activate = { [tree, m] in
                if node.folder {
                  tree.toggle(node.id)
                } else {
                  let previous = m.path
                  m.open(Hit(path: node.id))
                  if previous != m.path && m.path == node.id { tree.clickedFile = node.id }
                }
              }
              Button(action: activate) {
                HStack(spacing: 5) {
                  if node.folder {
                    Image(systemName: tree.isOpen(node.id) ? "chevron.down" : "chevron.right")
                      .font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.muted).frame(
                        width: 11)
                    Image(systemName: "folder.fill").foregroundStyle(
                      node.title == "src" ? Color.highlight : Color(rgb: 0x939AA9)
                    ).frame(width: 15)
                  } else {
                    FileBadge(file: node.title).frame(width: 15).padding(.leading, 16)
                  }
                  Text(node.title).font(.system(size: 13)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(
                      m.info.changes?[node.id] == nil && m.drafts[node.id] == nil ? Color(rgb: 0xD6D9DF) : Color(rgb: 0x75ACF5))
                  Spacer(minLength: 0)
                }.padding(.leading, CGFloat(node.depth) * 13 + 5).padding(.trailing, 4).frame(
                  height: 24
                )
                .background(
                  node.id == m.path ? Color.selectedRow : Color.clear,
                  in: RoundedRectangle(cornerRadius: 4)
                )
                .contentShape(Rectangle())
              }.buttonStyle(.plain)
                .background(ProjectRowInput(model: m, path: node.id, activate: activate))
                .allowsHitTesting(false)
                .id(node.id).help(node.id)
            }
          }
          .frame(width: max(tree.rowWidth, viewport.size.width - 10))
          .frame(minHeight: viewport.size.height, alignment: .topLeading)
          .padding(.horizontal, 5)
        }
      }
      .onChange(of: m.info.files, initial: true) {
        tree.rebuild(m.info.files ?? [], selected: m.path)
        DispatchQueue.main.async { reader.scrollTo(m.path, anchor: .leading) }
      }
      .onChange(of: m.path) {
        // Direct selections are already visible. Preserve both scroll offsets.
        let clicked = tree.clickedFile
        tree.clickedFile = nil
        guard clicked != m.path else { return }
        tree.reveal(m.path)
        DispatchQueue.main.async { reader.scrollTo(m.path, anchor: .leading) }
      }
      .onReceive(NotificationCenter.default.publisher(for: .init("Collapse"))) { _ in
        tree.collapse()
      }
      .onReceive(NotificationCenter.default.publisher(for: .init("Reveal"))) { _ in
        tree.reveal(m.path)
        DispatchQueue.main.async { reader.scrollTo(m.path, anchor: .leading) }
      }
    }
  }
}
