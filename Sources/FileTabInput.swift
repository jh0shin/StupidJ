import AppKit
import SwiftUI

// Measure the visible tabs in window coordinates, including zoom and horizontal scrolling.
struct FileTabInput: NSViewRepresentable {
  let model: Workspace
  let file: String

  func makeNSView(context: Context) -> FileTabHitView {
    let view = FileTabHitView()
    view.model = model
    model.fileTabViews.add(view)
    return view
  }

  func updateNSView(_ view: FileTabHitView, context: Context) {
    view.file = file
    view.toolTip = file
  }
}

final class FileTabHitView: NSView {
  weak var model: Workspace?
  var file = ""
  private var start: NSPoint?
  private var closing = false
  private var dragging = false

  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func overClose(_ point: NSPoint) -> Bool {
    abs(convert(point, from: nil).x - (bounds.maxX - 18)) <= 9
  }

  override func mouseDown(with event: NSEvent) {
    start = event.locationInWindow
    closing = overClose(event.locationInWindow)
    dragging = false
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start, let model else { return }
    let point = event.locationInWindow
    guard dragging || abs(point.x - start.x) >= 4 else { return }
    if !dragging {
      dragging = true
      wantsLayer = true
      layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
    }
    autoscroll(with: event)
    guard let from = model.session.tabs.firstIndex(of: file) else { return }
    for view in model.fileTabViews.allObjects where view.window === window && view !== self {
      let rect = view.convert(view.bounds, to: nil)
      guard rect.minX <= point.x, point.x < rect.maxX,
        let to = model.session.tabs.firstIndex(of: view.file),
        to > from ? point.x >= rect.midX : point.x <= rect.midX else { continue }
      var tabs = model.session.tabs
      tabs.remove(at: from)
      tabs.insert(file, at: to)
      model.session.tabs = tabs
      break
    }
  }

  override func mouseUp(with event: NSEvent) {
    defer { start = nil; dragging = false; layer?.backgroundColor = nil }
    guard start != nil, let model else { return }
    if dragging { model.persist(); return }
    let point = event.locationInWindow
    guard bounds.contains(convert(point, from: nil)), closing == overClose(point) else { return }
    if closing {
      model.closeFile(file)
    } else if file == model.path && model.patch != nil && model.preview.isEmpty {
      model.closeTab()
    } else if file != model.path || !model.preview.isEmpty {
      model.open(Hit(path: file))
    }
  }
}
