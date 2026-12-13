import SwiftUI

struct CommitDraft: Encodable {
  var paths = Set<String>()
  var message = ""
  var amend = false
  var push = false
}

extension Workspace {
  func refreshChanges() {
    call(["inventory"]) { [self] result in
      info = result
      refreshMarkers()
      commitDraft.paths.formIntersection(visibleChanges.keys)
    }
  }

  func commitSelection(push: Bool) {
    guard !busy, !commitDraft.paths.isEmpty,
      !commitDraft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    var draft = commitDraft
    draft.push = push
    guard let data = try? JSONEncoder().encode(draft) else { return }
    let args = ["commit-selected", String(decoding: data, as: UTF8.self)]
    let title = (draft.amend ? "Amend" : "Commit") + (push ? " and Push" : "")
    let failed: (String) -> Void = { [self] error in
      busy = false
      refreshChanges()
      let alert = NSAlert()
      alert.messageText = title
      alert.informativeText = error
      alert.runModal()
    }
    busy = true
    let unsaved = draft.paths.intersection(drafts.keys)
    for path in unsaved.sorted() {
      saveDraft(path, refresh: false)
      if drafts[path] != nil {
        failed("Could not save \(path)\n\(status)")
        return
      }
    }
    if !unsaved.isEmpty { refreshChanges() }
    call(args, onError: failed) { [self] review in
      guard let token = review.token, draft.paths.isDisjoint(with: drafts.keys),
        confirm(title, review.message ?? "") else {
        busy = false
        return
      }
      status = title + "…"
      call(args + [token], onError: failed) { [self] result in
        busy = false
        commitDraft = CommitDraft()
        status = result.message ?? title
        refreshChanges()
        gitRefresh += 1
        if status.contains("failed") {
          let alert = NSAlert()
          alert.messageText = "Local commit created"
          alert.informativeText = status
          alert.runModal()
        }
      }
    }
  }
}

struct CommitPanel: View {

  @ObservedObject var m: Workspace
  @State private var expanded = true
  @State private var autofill: String?
  private var paths: [String] { m.visibleChanges.keys.sorted() }

  func check(_ title: String, _ checked: Bool, mixed: Bool = false, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Image(systemName: mixed ? "minus.square.fill" : checked ? "checkmark.square.fill" : "square")
        .foregroundStyle(checked || mixed ? Color.highlight : .secondary)
        .font(.system(size: 15)).frame(width: 20, height: 22)
    }.buttonStyle(CanvasButtonStyle(model: m, title: title)).accessibilityLabel(title)
  }

  var changes: some View {
    let paths = self.paths
    let selected = m.commitDraft.paths
    let all = !paths.isEmpty && selected.count == paths.count
    return VStack(spacing: 2) {
      HStack(spacing: 4) {
        Button {
          expanded.toggle()
        } label: {
          Image(systemName: expanded ? "chevron.down" : "chevron.right").frame(width: 14)
        }.buttonStyle(CanvasButtonStyle(model: m, title: "Toggle changes"))
        check("Select all changes", all, mixed: !all && !selected.isEmpty) {
          m.commitDraft.paths = all ? [] : Set(paths)
        }
        Text("Changes").bold()
        Text("\(selected.count)/\(paths.count)").foregroundStyle(Color.muted)
        Spacer()
        Button {
          m.refreshChanges()
        } label: {
          Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
        }.buttonStyle(CanvasButtonStyle(model: m, title: "Refresh changes"))
      }.padding(.horizontal, 4).background(Color.selectedRow, in: RoundedRectangle(cornerRadius: 4))
      ScrollView {
        LazyVStack(spacing: 0) {
          if paths.isEmpty { Text("No local changes").foregroundStyle(Color.muted).padding(8) }
          if expanded {
            ForEach(paths, id: \.self) { path in
              let code = m.info.changes?[path] ?? "M"
              let unsaved = m.drafts[path] != nil
              HStack(spacing: 5) {
                check("Select " + path, selected.contains(path)) {
                  if !m.commitDraft.paths.insert(path).inserted { m.commitDraft.paths.remove(path) }
                }
                HStack(spacing: 5) {
                  FileBadge(file: path)
                  Text((path as NSString).lastPathComponent).foregroundStyle(
                    code.contains("D")
                      ? Color.red : code.contains("A") || code == "??" ? .green : .blue)
                  Text((path as NSString).deletingLastPathComponent).font(.caption)
                    .foregroundStyle(Color.muted).layoutPriority(-1)
                  Spacer(minLength: 0)
                  if unsaved {
                    Circle().fill(.orange).frame(width: 7, height: 7).help("Unsaved changes")
                  }
                  Text(code).font(.caption.monospaced()).foregroundStyle(Color.muted)
                }.lineLimit(1).truncationMode(.middle).frame(height: 24)
                  .changeRow(m, path: path, order: paths, source: "commit") { m.diff(path) }
              }.padding(.leading, 22)
            }
          }
        }
      }
    }
  }

  func submit(_ push: Bool) -> some View {
    Button {
      m.commitSelection(push: push)
    } label: {
      Text(push ? "Commit & Push…" : "Commit").font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 8).frame(height: 27)
        .background(
          push ? Color.gray.opacity(0.18) : Color.highlight, in: RoundedRectangle(cornerRadius: 5))
    }.buttonStyle(CanvasButtonStyle(model: m, title: push ? "Commit and Push" : "Commit"))
  }

  var body: some View {
    let disabled =
      m.commitDraft.paths.isEmpty
      || m.commitDraft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let willSave = !m.commitDraft.paths.isDisjoint(with: m.drafts.keys)
    return GeometryReader { area in
      let listHeight = max(72, area.size.height - (willSave ? 204 : 184))
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          changes.frame(height: listHeight)
          Divider()
          HStack {
            check("Amend last commit", m.commitDraft.amend) {
              m.commitDraft.amend.toggle()
              if m.commitDraft.amend {
                let original = m.commitDraft.message
                autofill = nil
                m.call(["last-message"]) { result in
                  if m.commitDraft.amend && m.commitDraft.message == original && original.isEmpty {
                    autofill = result.message
                    m.commitDraft.message = result.message ?? ""
                  }
                }
              } else if m.commitDraft.message == autofill {
                m.commitDraft.message = ""
              }
            }
            Text("Amend")
            Spacer()
            Text(m.branch).lineLimit(1).truncationMode(.middle).foregroundStyle(Color.highlight)
          }
          TextEditor(text: $m.commitDraft.message).font(.body).scrollContentBackground(.hidden)
            .padding(5).frame(height: 82).background(Color.canvas)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray.opacity(0.5)))
            .overlay(alignment: .topLeading) {
              if m.commitDraft.message.isEmpty {
                Text("Commit message").foregroundStyle(Color.muted).padding(8).allowsHitTesting(
                  false)
              }
            }
          if willSave {
            Text("Selected files save before review").font(.caption).foregroundStyle(Color.muted)
          }
          HStack(spacing: 5) {
            submit(false)
            submit(true)
          }
          .disabled(disabled).opacity(disabled ? 0.5 : 1)
        }.padding(.horizontal, 8).padding(.bottom, 6)
      }
    }.disabled(m.busy).onAppear { m.refreshChanges() }
      .onChange(of: m.visibleChanges) {
        m.commitDraft.paths.formIntersection(m.visibleChanges.keys)
      }
  }
}
