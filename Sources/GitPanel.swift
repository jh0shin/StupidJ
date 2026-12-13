import SwiftUI

struct Revision: Decodable, Identifiable {
  let id, subject, author, labels: String
  let date: Double
  let lane: Int
  let incoming: Bool
  let edges: [[Int]]
}
struct Change: Decodable {
  let path, previous, kind, old, new, modes: String
}
struct PatchRow: Decodable {
  let a, b: [String]?
  let group: Int
}
struct Patch: Identifiable {
  let id = UUID()
  let file: Change
  let parent, commit: String
  let data: Reply
}

struct GitPanel<Local: View>: View {
  @ObservedObject var m: Workspace
  let local: Local
  @State private var log = Reply()
  @State private var refs = [String]()
  @State private var details = Reply()
  @State private var ref = ""
  @State private var query = ""
  @State private var selected = ""
  @State private var expanded = ""
  @State private var limit = 300
  @State private var changes = false
  @State private var token = UUID()
  @State private var note = ""

  func refresh() {
    let key = UUID()
    token = key
    expanded = ""
    selected = ""
    log = Reply()
    note = "Loading…"
    m.call(["history", ref, String(limit)], onError: { if key == token { note = $0 } }) { result in
      guard key == token else { return }
      if let updated = result.refs, updated != refs { refs = updated }
      log = result
      note = (result.commits ?? []).isEmpty ? "No commits" : ""
    }
  }

  func inspect(_ id: String) {
    selected = id
    expanded = id
    details = Reply(message: "Loading…")
    m.call(["commit-files", id], onError: { if expanded == id { details = Reply(message: $0) } }) {
      if expanded == id { details = $0 }
    }
  }

  func compare(_ file: Change) {

    m.request += 1
    let request = m.request
    let commit = expanded
    let parent = details.parent ?? ""
    m.call(["revision-diff", file.old, file.new]) { result in
      guard request == m.request else { return }
      m.persist()
      m.show("", title: file.path)
      m.patch = Patch(file: file, parent: parent, commit: commit, data: result)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Git").bold()
        ForEach([false, true], id: \.self) { item in
          Button(item ? "Local Changes" : "Log") { changes = item }
            .buttonStyle(CanvasButtonStyle(model: m)).padding(.horizontal, 9).padding(.vertical, 4)
            .background(
              changes == item ? Color.selectedRow : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
        if !changes {
          TextField("Message, author or hash", text: $query).frame(maxWidth: 300)
        }
        Spacer()
        Button {
          if changes { m.load(m.root) } else { refresh() }
        } label: {
          Image(systemName: "arrow.clockwise")
        }
        Button {
          m.gitVisible = false
        } label: {
          Image(systemName: "minus")
        }
      }.buttonStyle(CanvasButtonStyle(model: m)).padding(.horizontal, 12).frame(height: 36)
      Divider()
      if changes {
        local.padding(8)
      } else {
        HSplitView {
          references.frame(minWidth: 130, idealWidth: 190, maxWidth: 320)
          history.frame(minWidth: 345)
          if !expanded.isEmpty { inspector.frame(minWidth: 220, idealWidth: 310, maxWidth: 480) }
        }
      }
    }.background(Color.canvas).onAppear { refresh() }.onChange(of: m.gitRefresh) { refresh() }
  }

  func reference(_ name: String, _ key: String) -> some View {
    Button {
      guard ref != key else { return }
      ref = key
      limit = 300
      refresh()
    } label: {
      Text(name).lineLimit(1).truncationMode(.middle).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        .background(ref == key ? Color.selectedRow : .clear).contentShape(Rectangle())
    }.buttonStyle(CanvasButtonStyle(model: m, title: name)).help(name)
  }

  var references: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 1) {
        reference("All branches", "")
        ForEach(["heads", "remotes", "tags"], id: \.self) { category in
          let prefix = "refs/" + category + "/"
          Text(category == "heads" ? "LOCAL" : category.uppercased())
            .font(.caption.bold()).foregroundStyle(Color.muted).padding(7)
          ForEach(refs.filter { $0.hasPrefix(prefix) }, id: \.self) { key in
            reference("   " + key.dropFirst(prefix.count), key)
          }
        }
      }.padding(5)
    }
  }

  var history: some View {
    let matches = (log.commits ?? []).filter {
      query.isEmpty
        || [$0.subject, $0.author, $0.id, $0.labels].contains {
          $0.localizedCaseInsensitiveContains(query)
        }
    }
    return ScrollView {
      LazyVStack(spacing: 0) {
        if matches.isEmpty { Text(note.isEmpty ? "No matches in loaded commits" : note).padding() }
        ForEach(matches) { item in
          HStack(spacing: 7) {
            if query.isEmpty { LaneGraph(item: item) }
            Text(item.subject).frame(maxWidth: .infinity, alignment: .leading)
            if !item.labels.isEmpty {
              Text(item.labels).foregroundStyle(.mint).frame(maxWidth: 124).help(item.labels)
            }
            Text(item.author).frame(width: 94, alignment: .leading)
            Text(
              Date(timeIntervalSince1970: item.date),
              format: .dateTime.month().day().hour().minute()
            )
            .font(.caption).foregroundStyle(Color.muted).frame(width: 112)
          }.lineLimit(1).padding(.horizontal, 6).frame(height: 26)
            .background(selected == item.id ? Color.selectedRow : .clear).contentShape(Rectangle())
            .background(HeaderInput(model: m, title: item.subject) { hit in
              selected = item.id
              if hit.clickCount == 2 || !expanded.isEmpty { inspect(item.id) }
            })
            .allowsHitTesting(false)
            .help(item.id.prefix(9) + "  " + item.subject + "\nDouble-click to show changed files")
        }
        if log.more == true {
          Button("Load more") {
            limit += 300
            refresh()
          }.buttonStyle(CanvasButtonStyle(model: m)).padding()
        }
      }
    }
  }

  var inspector: some View {
    let directories = Dictionary(grouping: details.changeset ?? []) {
      ($0.path as NSString).deletingLastPathComponent
    }
    let order = directories.keys.sorted().flatMap { directories[$0]!.map(\.path) }
    return Group {
      VStack(spacing: 4) {
        HStack {
          Text(String(expanded.prefix(8))).monospaced()
          Text("\(details.changeset?.count ?? 0) files").foregroundStyle(Color.muted)
          Spacer()
          Button {
            expanded = ""
          } label: {
            Image(systemName: "xmark")
          }.buttonStyle(CanvasButtonStyle(model: m))
        }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 2) {
            ForEach(directories.keys.sorted(), id: \.self) { folder in
              if !folder.isEmpty {
                Label(folder, systemImage: "folder").lineLimit(1).truncationMode(.middle).help(
                  folder)
              }
              ForEach(directories[folder] ?? [], id: \.path) { file in
                HStack {
                  Text(file.kind).foregroundStyle(file.kind == "D" ? Color.red : .green)
                  FileBadge(file: file.path)
                  Text((file.path as NSString).lastPathComponent).truncationMode(.head).lineLimit(
                    1
                  ).foregroundStyle(.blue)
                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
                  .changeRow(m, path: file.path, order: order, source: expanded) { compare(file) }
                  .help(
                    file.previous == file.path ? file.path : file.previous + " → " + file.path)
              }
            }
          }
        }
        Divider()
        ScrollView {
          Text(details.message ?? "").textSelection(.enabled).font(
            .system(.body, design: .monospaced)
          ).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 66)
      }.padding(8)
    }
  }
}

struct LaneGraph: View {
  let item: Revision
  var body: some View {
    Canvas { context, size in
      func point(_ lane: Int, _ y: CGFloat) -> CGPoint { CGPoint(x: 8 + CGFloat(lane) * 11, y: y) }
      func color(_ lane: Int) -> Color { [Color.purple, .teal, .orange, .blue, .pink][lane % 5] }
      func line(_ a: CGPoint, _ b: CGPoint, _ lane: Int) {
        var path = Path()
        path.move(to: a)
        path.addLine(to: b)
        context.stroke(path, with: .color(color(lane)), lineWidth: 1.6)
      }
      let center = point(item.lane, 13)
      if item.incoming { line(point(item.lane, 0), center, item.lane) }
      for edge in item.edges {
        line(point(edge[0], edge[0] == item.lane ? 13 : 0), point(edge[1], 26), edge[1])
      }
      context.fill(
        Path(ellipseIn: CGRect(x: center.x - 4, y: 9, width: 8, height: 8)),
        with: .color(color(item.lane)))
    }.frame(
      width: CGFloat(18 + 11 * max(item.lane, item.edges.flatMap { $0 }.max() ?? 0)), height: 26)
  }
}

struct PatchView: View {
  let patch: Patch
  @State private var position = 0

  func side(_ rows: [PatchRow], left: Bool, width: CGFloat) -> some View {
    ScrollView(.horizontal) {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(rows.indices, id: \.self) { index in
          let row = rows[index]
          let value = left ? row.a : row.b
          HStack(spacing: 8) {
            Text(value?.first ?? "").foregroundStyle(Color.muted).frame(
              width: 48, alignment: .trailing)
            Text(value?.last ?? "").fixedSize().textSelection(.enabled)
          }.frame(minWidth: width, maxWidth: .infinity, minHeight: 21, alignment: .leading)
            .background(
              row.group == 0
                ? Color.clear
                : (value == nil
                  ? Color.gray.opacity(0.1) : (left ? Color.red : .green).opacity(0.18))
            )
            .id(left ? index : -index - 1)
        }
      }.font(.system(size: 12, design: .monospaced))
    }.frame(width: width)
  }

  var body: some View {
    let rows = patch.data.lines ?? []
    let stops = rows.indices.filter {
      rows[$0].group > 0 && ($0 == 0 || rows[$0 - 1].group != rows[$0].group)
    }
    return ScrollViewReader { reader in
      VStack(spacing: 0) {
        HStack {
          Text(patch.file.path).lineLimit(1).truncationMode(.middle)
          Spacer()
          Text("\(stops.count) hunks")
          Button {
            position -= 1
            reader.scrollTo(stops[position], anchor: .center)
          } label: {
            Image(systemName: "arrow.up")
          }.disabled(position == 0)
          Button {
            position += 1
            reader.scrollTo(stops[position], anchor: .center)
          } label: {
            Image(systemName: "arrow.down")
          }.disabled(position + 1 >= stops.count)
        }.padding(7).background(Color.chrome)
        HStack {
          Text(
            "🔒 " + (patch.parent.isEmpty ? "Empty tree" : String(patch.parent.prefix(8))) + "  "
              + patch.file.previous
          )
          .frame(maxWidth: .infinity, alignment: .leading)
          Text("🔒 " + (patch.parent == "HEAD" ? patch.commit : String(patch.commit.prefix(8))) + "  " + patch.file.path)
            .frame(maxWidth: .infinity, alignment: .leading)
        }.lineLimit(1).truncationMode(.middle).padding(6).foregroundStyle(Color.muted)
        Divider()
        GeometryReader { geo in
          let width = (geo.size.width - 1) / 2
          ScrollView {
            if rows.isEmpty {
              Text((patch.data.message ?? "") + " · " + patch.file.modes).padding()
            } else {
              HStack(alignment: .top, spacing: 0) {
                side(rows, left: true, width: width)
                Divider()
                side(rows, left: false, width: width)
              }
            }
          }
        }
      }.background(Color.canvas)
    }
  }
}

struct GitDivider: NSViewRepresentable {
  let model: Workspace
  let height: CGFloat
  let maximum: CGFloat
  let setHeight: (CGFloat) -> Void

  func makeNSView(context: Context) -> GitDividerView {
    let view = GitDividerView()
    model.gitDivider = view
    return view
  }

  func updateNSView(_ view: GitDividerView, context: Context) {
    view.height = height
    view.maximum = maximum
    view.setHeight = setHeight
  }
}

final class GitDividerView: NSView {
  var height: CGFloat = 0
  var maximum: CGFloat = 0
  var setHeight: ((CGFloat) -> Void)?
  private var startY: CGFloat = 0
  private var startHeight: CGFloat = 0

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .resizeUpDown)
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.secondaryLabelColor.setFill()
    NSBezierPath(roundedRect: NSRect(x: bounds.midX - 20, y: bounds.midY - 1.5,
      width: 40, height: 3), xRadius: 1.5, yRadius: 1.5).fill()
  }

  func begin(_ event: NSEvent) {
    startY = event.locationInWindow.y
    startHeight = height
  }

  func resize(_ event: NSEvent) {
    guard let window = window as? ProjectWindow else { return }
    let delta = (event.locationInWindow.y - startY) / window.canvas.scale
    setHeight?(min(maximum, max(195, startHeight + delta)))
  }
}
