import AppKit
import SwiftUI

extension Workspace {
  func confirm(_ title: String, _ details: String) -> Bool {
    let alert = NSAlert()
    alert.messageText = title
    let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 550, height: 260))
    area.hasVerticalScroller = true
    let text = NSTextView(frame: area.bounds)
    text.isEditable = false
    text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
    text.isVerticallyResizable = true
    text.autoresizingMask = .width
    text.string = details
    area.documentView = text
    alert.accessoryView = area
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: title)
    return alert.runModal() == .alertSecondButtonReturn
  }

  func gitAction(_ op: String, _ file: String = "") {
    guard !busy, canLeave() else { return }
    var value = ""
    if ["Rename file", "Rename branch", "Commit"].contains(op) {
      let dialog = NSAlert()
      dialog.messageText = op == "Commit" ? "Commit message" : op + " →"
      let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
      dialog.accessoryView = field
      dialog.window.initialFirstResponder = field
      dialog.addButton(withTitle: "Review")
      dialog.addButton(withTitle: "Cancel")
      guard dialog.runModal() == .alertFirstButtonReturn else { return }
      value = field.stringValue
    }
    let args = ["git", op, file, value]
    busy = true
    call(args) { [self] r in
      guard let token = r.token, !hasDrafts, confirm(op, r.message ?? "") else {
        busy = false
        return
      }
      status = "Git · " + op
      call(args + [token]) { [self] result in
        busy = false
        if !hasDrafts {
          if op == "Rename file" {
            let next = ((file as NSString).deletingLastPathComponent as NSString)
              .appendingPathComponent(value)
            session.tabs = session.tabs.map { $0 == file ? next : $0 }
            if path == file { session.active = next }
          }
          load(root)
          gitVisible = true
        }
        status = result.message ?? ""
      }
    }
  }

  func lint() {
    if let task = lintTask {
      task.interrupt()
      return
    }
    guard !root.isEmpty, !hasDrafts, !busy else {
      status = "Save before running ktlint"
      return
    }
    let gradle = FileManager.default.isExecutableFile(atPath: root + "/gradlew")
    let name = gradle ? "./gradlew ktlintCheck" : "ktlint"
    guard
      confirm(
        "Run ktlint", root + "\n\n" + name + "\n\nOnly run scripts from trusted repositories.")
    else { return }
    let task = Process()
    let pipe = Pipe()
    task.currentDirectoryURL = URL(fileURLWithPath: root)
    task.executableURL = URL(fileURLWithPath: gradle ? root + "/gradlew" : "/usr/bin/env")
    task.arguments = gradle ? ["ktlintCheck"] : ["ktlint"]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
    task.environment = env
    task.standardOutput = pipe
    task.standardError = pipe
    task.standardInput = FileHandle.nullDevice
    do { try task.run() } catch {
      status = error.localizedDescription
      return
    }
    lintTask = task
    let dir = root
    status = name + "…"
    DispatchQueue.global().async {
      var tail = Data()
      while let chunk = try? pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
        tail.append(chunk)
        if tail.count > 512000 { tail.removeFirst(tail.count - 512000) }
      }
      task.waitUntilExit()
      let output = String(decoding: tail, as: UTF8.self)
      DispatchQueue.main.async { [self] in
        lintTask = nil
        let result = "ktlint · exit \(task.terminationStatus)"
        status = result
        let alert = NSAlert()
        alert.messageText = result
        alert.informativeText = dir
        let area = NSScrollView(frame: NSRect(x: 0, y: 0, width: 650, height: 360))
        let text = NSTextView(frame: area.bounds)
        text.string = output
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.autoresizingMask = .width
        area.hasVerticalScroller = true
        area.documentView = text
        alert.accessoryView = area
        alert.runModal()
      }
    }
  }
}
