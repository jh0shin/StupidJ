import AppKit
import SwiftUI

struct HeaderInput: NSViewRepresentable {
  let model: Workspace
  let title: String
  let action: ((HeaderHitView) -> Void)?
  @Environment(\.isEnabled) private var enabled

  func makeNSView(context: Context) -> HeaderHitView {
    let view = HeaderHitView()
    model.headerViews.add(view)
    return view
  }

  func updateNSView(_ view: HeaderHitView, context: Context) {
    view.toolTip = title.isEmpty ? nil : title
    view.action = enabled ? action : nil
  }
}

final class HeaderHitView: NSView {
  var clickCount = 1
  var modifiers: NSEvent.ModifierFlags = []
  var action: ((HeaderHitView) -> Void)?

  func showTrees(_ model: Workspace) {
    let menu = NSMenu()
    for tree in model.info.trees ?? [] {
      let item = menu.addItem(withTitle: tree.title + "    " + tree.path,
        action: #selector(selectTree(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = tree.path
    }
    workspace = model
    menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.minY), in: self)
  }

  private weak var workspace: Workspace?
  @objc private func selectTree(_ item: NSMenuItem) {
    guard let workspace, let path = item.representedObject as? String else { return }
    workspace.projects?.switchTree(path, in: workspace)
  }
}

// Use the rendered AppKit bounds for controls inside the zoomed hosting view.
struct CanvasButtonStyle: PrimitiveButtonStyle {
  let model: Workspace

  var title = ""

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(HeaderInput(model: model, title: title, action: { _ in configuration.trigger() }))
      .allowsHitTesting(false)
  }
}
