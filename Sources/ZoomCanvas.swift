import AppKit

// Keep SwiftUI, the native text view and picker in the same coordinate system.
final class ZoomCanvas: NSView {
  private(set) var steps = 0
  var scale: CGFloat { CGFloat(10 + steps) / 10 }

  func applyZoom(_ value: Int) {
    steps = min(5, max(-3, value))
    let minimum = NSSize(width: ceil(870 * scale), height: ceil(560 * scale))
    if let window {
      window.contentMinSize = minimum
      if !window.styleMask.contains(.fullScreen),
        frame.width < minimum.width || frame.height < minimum.height {
        window.setContentSize(NSSize(
          width: max(frame.width, minimum.width), height: max(frame.height, minimum.height)))
      }
    }
    resizeWorkspace()
    (window as? ProjectWindow)?.model.picker?.applyZoom()
  }

  override func resizeSubviews(withOldSize oldSize: NSSize) {
    resizeWorkspace()
  }

  private func resizeWorkspace() {
    guard frame.width > 0, frame.height > 0 else { return }
    bounds = NSRect(x: 0, y: 0, width: frame.width / scale, height: frame.height / scale)
    layoutContents()
    needsLayout = true
  }

  override func layout() {
    super.layout()
    // A native tab bar can change scaled bounds after resizeSubviews returns.
    layoutContents()
  }

  private func layoutContents() {
    if let host = subviews.first, host.frame != bounds { host.frame = bounds }
    for popup in subviews.dropFirst() {
      popup.setFrameOrigin(NSPoint(
        x: max(0, min(popup.frame.minX, bounds.width - popup.frame.width)),
        y: max(0, min(popup.frame.minY, bounds.height - popup.frame.height))))
    }
  }
}
