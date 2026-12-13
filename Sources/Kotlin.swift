import AppKit
import Foundation

/// All pipe traffic is serialized. stdin EOF also shuts down the child on app exit.
final class KotlinClient {
  private let queue = DispatchQueue(label: "nano.kotlin", qos: .userInitiated)
  private var process: Process?
  private var input: FileHandle?
  private var output: FileHandle?

  private func start() throws {
    let resources = Bundle.main.resourceURL!
    let lab = try String(contentsOf: resources.appendingPathComponent("lab-path"), encoding: .utf8)
    let task = Process()
    let to = Pipe()
    let from = Pipe()
    task.executableURL = resources.appendingPathComponent("python")
    task.currentDirectoryURL = resources
    task.arguments = ["-I", "-u", resources.appendingPathComponent("semantic.py").path, lab]
    task.standardInput = to
    task.standardOutput = from
    try task.run()
    process = task
    input = to.fileHandleForWriting
    output = from.fileHandleForReading
  }
  private func close() {
    try? input?.close()
    process?.waitUntilExit()
    try? output?.close()
    process = nil
    input = nil
    output = nil
  }
  func stop() { queue.async { self.close() } }
  func send(_ payload: [String: Any], completion: @escaping @MainActor (Reply) -> Void) {
    queue.async { [self] in
      var result = Reply()
      do {
        if process?.isRunning != true {
          close()
          try start()
        }
        var data = try JSONSerialization.data(withJSONObject: payload)
        data.append(10)
        try input!.write(contentsOf: data)
        var bytes = Data()
        while bytes.last != 10 {
          let chunk = output!.availableData
          guard !chunk.isEmpty else {
            throw CocoaError(.fileReadUnknown)
          }
          bytes.append(chunk)
        }
        result = try JSONDecoder().decode(Reply.self, from: bytes)
      } catch {
        result.error = error.localizedDescription
        close()
      }
      let reply = result
      DispatchQueue.main.async { completion(reply) }
    }
  }
}

extension Workspace {
  func stopKotlin() {
    kotlinEpoch += 1
    request += 1
    precise = false
    kotlinState = "Kotlin LSP"
    kotlin.stop()
  }
  func toggleKotlin() {
    guard info.files != nil else { return }
    kotlinPaused = precise
    if precise {
      stopKotlin()
      status = "Lightweight navigation"
      return
    }
    precise = true
    syncKotlin()
  }
  func syncKotlin() {
    guard precise else { return }
    kotlinState = "LSP · Syncing"
    let token = generation
    let epoch = kotlinEpoch
    kotlin.send(["root": root]) { [weak self] r in
      guard let self, self.generation == token, self.kotlinEpoch == epoch else { return }
      if let error = r.error {
        self.stopKotlin()
        self.status = error
        return
      }
      self.kotlinState = "Kotlin LSP"
      self.status = r.message ?? ""
    }
  }
  func definition(_ name: String, position: Int) {
    let token = generation
    let epoch = kotlinEpoch
    let id = request
    let text = editor.string as NSString
    let start = text.lineRange(for: NSRange(location: position, length: 0)).location
    let row = gutter.number(at: position) - 1
    let selection = editor.selectedRange()
    status = "Resolving \(name)…"
    kotlinState = "LSP · Resolving"
    kotlin.send([
      "root": root, "path": path, "position": ["line": row, "character": position - start],
      "text": editor.string,
    ]) { [weak self] r in
      guard let self, self.generation == token, self.kotlinEpoch == epoch else { return }
      self.kotlinState = "Kotlin LSP"
      if let error = r.error {
        self.stopKotlin()
        self.status = error
        return
      }
      guard self.request == id, !self.dirty, self.editor.selectedRange() == selection else {
        return
      }
      let hits = r.hits ?? []
      self.status = r.message ?? ""
      if hits.count == 1 {
        self.open(hits[0])
      } else if hits.isEmpty {
        self.status = "No local LSP target yet · retry ⌘B or use ⇧⌘F"
      } else {
        self.present(.symbols, hits: hits)
      }
    }
  }
}
