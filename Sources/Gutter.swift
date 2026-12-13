import AppKit

final class Gutter: NSRulerView {
  private weak var text: NSTextView?
  private var changed = IndexSet()
  private var deleted = IndexSet()
  var hunks: [[Int]] = [] {
    didSet {
      changed.removeAll()
      deleted.removeAll()
      for hunk in hunks where hunk.count == 2 {
        if hunk[1] == 0 { deleted.insert(hunk[0]) }
        else { changed.insert(integersIn: hunk[0]..<(hunk[0] + hunk[1])) }
      }
      redraw()
    }
  }

  private func mark(_ index: Int, y: CGFloat, height: CGFloat) {
    NSColor(rgb: 0x5273BF).setFill()
    let x = bounds.maxX - 5
    if changed.contains(index) {
      NSBezierPath(roundedRect: NSRect(x: x, y: y + 1, width: 4, height: height - 2),
        xRadius: 2, yRadius: 2).fill()
    }
    if deleted.contains(index) || (index == 1 && deleted.contains(0)) {
      NSRect(x: x - 2, y: y + (deleted.contains(index) ? height - 2 : 0), width: 6, height: 2).fill()
    }
  }
  private var starts = [0]
  init(_ editor: NSTextView, _ scroll: NSScrollView) {
    super.init(scrollView: scroll, orientation: .verticalRuler)
    text = editor
    clientView = editor
    ruleThickness = 54
    clipsToBounds = true
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(redraw), name: NSView.boundsDidChangeNotification,
      object: scroll.contentView)
  }
  required init(coder: NSCoder) { fatalError() }
  @objc func redraw() { needsDisplay = true }
  func update() {
    guard let text else { return }
    starts = [0]
    for (i, c) in text.string.utf16.enumerated() where c == 10 { starts.append(i + 1) }
    redraw()
  }
  func number(at offset: Int) -> Int {
    var low = 0
    var high = starts.count
    while low < high {
      let mid = (low + high) / 2
      if starts[mid] <= offset { low = mid + 1 } else { high = mid }
    }
    return low
  }
  override func drawHashMarksAndLabels(in rect: NSRect) {
    NSColor(rgb: 0x1E1F22).setFill()
    bounds.intersection(rect).fill()
    guard let text, let layout = text.layoutManager, let container = text.textContainer else {
      return
    }
    let visible = text.visibleRect.offsetBy(
      dx: -text.textContainerOrigin.x, dy: -text.textContainerOrigin.y)
    let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
      .foregroundColor: NSColor(rgb: 0x727681),
    ]
    if text.string.isEmpty && deleted.contains(0) {
      mark(1, y: convert(text.textContainerOrigin, from: text).y, height: 16)
    }
    layout.enumerateLineFragments(forGlyphRange: glyphs) { [self] box, _, _, range, _ in
      let offset = layout.characterIndexForGlyph(at: range.location)
      let index = number(at: offset)
      guard index > 0 && starts[index - 1] == offset else { return }
      let label = String(index) as NSString
      let y = convert(NSPoint(x: 0, y: box.minY + text.textContainerOrigin.y), from: text).y
      mark(index, y: y, height: box.height)
      var attrs = attrs
      if index == number(at: text.selectedRange().location) {
        attrs[.foregroundColor] = NSColor(rgb: 0xDFE1E5)
      }
      label.draw(
        at: NSPoint(x: ruleThickness - label.size(withAttributes: attrs).width - 8, y: y + 2),
        withAttributes: attrs)
    }
  }
}
