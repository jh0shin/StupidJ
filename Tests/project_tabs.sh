#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for repo in Alpha Beta; do
  git init -q "$tmp/$repo"
  touch "$tmp/$repo/Second.kt"
  echo "class $repo" > "$tmp/$repo/$repo.kt"
done
git -C "$tmp/Alpha" add Alpha.kt
git -C "$tmp/Alpha" -c user.name=Test -c user.email=test@example.org commit -qm "Rail fixture"
git -C "$tmp/Alpha" branch aaa-test
mkdir "$tmp/Alpha/sub"
cp "StupidJ.app/Contents/Resources/"{python,engine.py} "$tmp/"
touch "$tmp/lab-path"
cat > "$tmp/semantic.py" <<'PYTHON'
import sys
for line in sys.stdin:
    print('{"message":"Test LSP ready"}', flush=True)
PYTHON
sed '/^MainActor.assumeIsolated/,$d' Sources/main.swift > "$tmp/main.swift"
cat >> "$tmp/main.swift" <<'SWIFT'
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(.accessory)
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path
  let defaults = UserDefaults.standard
  for repo in ["Alpha", "Beta"] {
    defaults.set(false, forKey: "kotlinAuto:" + root + "/" + repo + "/.git")
  }
  defaults.set(CommandLine.arguments.last == "first" ? -2 : 2, forKey: "uiZoomSteps")
  if CommandLine.arguments.last == "first" { defaults.set([root + "/Alpha"], forKey: "projects") }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
    func projects() -> [ProjectWindow] { app.windows.compactMap { $0 as? ProjectWindow } }
    let a = projects().first { $0.title == "Alpha" }!
    app.activate(ignoringOtherApps: true)
    a.makeKeyAndOrderFront(nil)
    precondition(a.model.precise)
    let menus = app.mainMenu!.items.compactMap { $0.submenu }.flatMap { $0.items }
    precondition(menus.first { $0.title == "Open Project" }?.keyEquivalent == "")
    let find = menus.filter { $0.keyEquivalent == "o" }
    precondition(find.count == 1 && find[0].keyEquivalentModifierMask == [.command, .shift])
    let git = menus.first { $0.keyEquivalent == "9" }!
    delegate.command(git)
    precondition(a.model.gitVisible && a.model.sidebarVisible)
    delegate.command(git)
    precondition(!a.model.gitVisible)
    if CommandLine.arguments.last == "first" {
      delegate.openProject(root + "/Beta", from: a.model)
      a.model.editor.string = "unsaved"
      a.model.dirty = true
      delegate.openProject(root + "/Alpha/sub", from: a.model)
      precondition(a.model.editor.string == "unsaved" && a.model.dirty)
      a.model.dirty = false
    }
    precondition(a.tabbedWindows?.count == 2 && projects().count == 2)
    let b = projects().first { $0.title == "Beta" }!
    precondition(a.tabGroup?.selectedWindow === a)
    a.selectNextTab(nil)
    precondition(a.tabGroup?.selectedWindow === b)
    b.selectPreviousTab(nil)
    precondition(a.tabGroup?.selectedWindow === a)
    @MainActor func click(_ w: ProjectWindow, _ point: NSPoint) {
      func event(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
      }
      app.postEvent(event(.leftMouseUp), atStart: true)
      w.sendEvent(event(.leftMouseDown))
    }
    let tabY = a.contentLayoutRect.maxY + 14
    let firstRun = CommandLine.arguments.last == "first"
    precondition(a.tabbedWindows?.first === (firstRun ? a : b))
    click(a, NSPoint(x: a.frame.width * (firstRun ? 0.55 : 0.45), y: tabY))
    precondition(a.tabGroup?.selectedWindow === b)
    click(b, NSPoint(x: b.frame.width * (firstRun ? 0.45 : 0.55), y: tabY))
    precondition(a.tabGroup?.selectedWindow === a)
    @MainActor func moveProject(_ w: ProjectWindow, _ start: CGFloat, _ end: CGFloat) {
      func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: tabY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 1)!
      }
      app.postEvent(event(.leftMouseUp, end), atStart: true)
      for i in (1...12).reversed() {
        app.postEvent(event(.leftMouseDragged, start + (end-start)*CGFloat(i)/12), atStart: true)
      }
      w.sendEvent(event(.leftMouseDown, start))
    }
    if firstRun {
      moveProject(a, a.frame.width * 0.22, a.frame.width * 0.81)
      precondition(a.tabbedWindows?.first === b)
    }
    func checkLayout(_ window: ProjectWindow) {
      window.canvas.layoutSubtreeIfNeeded()
      let host = window.canvas.subviews.first!
      precondition(host.frame == window.canvas.bounds)
      precondition(host.convert(host.bounds, to: nil).maxY <= window.contentLayoutRect.maxY + 0.01)
    }
    checkLayout(a)
    if CommandLine.arguments.last == "second" {
      b.performClose(nil)
      precondition((a.tabbedWindows?.count ?? 1) == 1)
    }
    checkLayout(a)
    a.model.info.files = ["Alpha.kt", "Second.kt", "sub/Nested.kt"] + (0..<100).map { "Z\($0).kt" }
    a.model.session.active = ""
    a.model.session.tabs = ["Alpha.kt", "Second.kt"]
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      @MainActor func railClick(_ y: CGFloat, fromTop: Bool) {
        let bounds = a.canvas.convert(a.canvas.bounds, to: nil)
        let scale = a.canvas.scale
        let point = NSPoint(x: bounds.minX + 21 * scale,
          y: fromTop ? bounds.maxY - y * scale : bounds.minY + y * scale)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
          a.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.windowNumber,
            context: nil, eventNumber: 8, clickCount: 1, pressure: 1)!)
        }
      }
      railClick(107, fromTop: true)
      precondition(a.model.mode == .search)
      railClick(148, fromTop: true)
      precondition(a.model.mode == .commit)
      railClick(66, fromTop: true)
      precondition(a.model.mode == .files && a.model.sidebarVisible)
      railClick(92, fromTop: false)
      precondition(a.model.gitVisible)
      railClick(92, fromTop: false)
      precondition(!a.model.gitVisible && a.model.sidebarVisible)
      print("Rail clicks OK at scale", a.canvas.scale)
      let rect = a.model.scroll.convert(a.model.scroll.bounds, to: nil)
      click(a, NSPoint(x: rect.minX + 3, y: rect.maxY + 14))
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        precondition(a.model.path == "Alpha.kt")
        let views = a.model.fileTabViews.allObjects
        let first = views.first { $0.file == "Alpha.kt" }!
        let second = views.first { $0.file == "Second.kt" }!
        let y = first.convert(first.bounds, to: nil).midY
        let x = first.convert(first.bounds, to: nil).midX
        let dest = second.convert(second.bounds, to: nil).midX + 5
        @MainActor func send(_ type: NSEvent.EventType, _ x: CGFloat) {
          a.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: a.windowNumber, context: nil, eventNumber: 2,
            clickCount: 1, pressure: 1)!)
        }
        send(.leftMouseDown, x)
        send(.leftMouseDragged, dest)
        send(.leftMouseUp, dest)
        precondition(a.model.session.tabs == ["Second.kt", "Alpha.kt"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
          precondition(second.convert(second.bounds, to: nil).midX < first.convert(first.bounds, to: nil).midX)
          let close = second.convert(NSPoint(x: second.bounds.maxX - 18, y: second.bounds.midY), to: nil)
          send(.leftMouseDown, close.x)
          send(.leftMouseUp, close.x)
          precondition(a.model.session.tabs == ["Alpha.kt"])
          @MainActor func clickRow(_ path: String) {
            let row = a.model.projectRows.allObjects.first { $0.path == path && $0.window === a }!
            let frame = row.convert(row.bounds, to: nil)
            let point = NSPoint(x: frame.midX, y: frame.minY + 2)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
              a.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.windowNumber,
                context: nil, eventNumber: 4, clickCount: 1, pressure: 1)!)
            }
          }
          clickRow("sub")
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            precondition(a.model.projectRows.allObjects.contains { $0.path == "sub/Nested.kt" })
            @MainActor func secondOrigin() -> NSPoint {
              let row = a.model.projectRows.allObjects.first { $0.path == "Second.kt" && $0.window === a }!
              return row.convert(row.bounds, to: nil).origin
            }
            let before = secondOrigin()
            clickRow("Second.kt")
            precondition(a.model.path == "Second.kt")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
              precondition(secondOrigin() == before, "Project row moved after selection")
              let controls = a.model.headerViews.allObjects.filter { $0.window === a }
            precondition(controls.contains { $0.toolTip == "Git  ⌘9" })
            precondition(controls.first { $0.toolTip == "Save  ⌘S" }!.action == nil)
            let find = controls.first { $0.toolTip == "Find File  ⇧⌘O" }!
            let frame = find.convert(find.bounds, to: nil)
            let canvas = a.canvas.convert(a.canvas.bounds, to: nil)
            let scale = canvas.height / a.canvas.bounds.height
            let edge = canvas.maxY - 33 * scale + 2
            @MainActor func headerEvent(_ type: NSEvent.EventType, _ y: CGFloat) {
              a.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: frame.midX, y: y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: a.windowNumber, context: nil, eventNumber: 5, clickCount: 1, pressure: 1)!)
            }
            headerEvent(.leftMouseDown, edge)
            headerEvent(.leftMouseUp, edge - 5)
            precondition(a.model.picker == nil)
            headerEvent(.leftMouseDown, edge)
            headerEvent(.leftMouseUp, edge)
            precondition(a.model.picker != nil)
            a.model.picker?.close()
            print("Header, project row position, project and file tabs OK")
            guard firstRun else {
              railClick(92, fromTop: false)
              @MainActor func press(_ title: String, count: Int, flags: NSEvent.ModifierFlags = [], then: @escaping @MainActor () -> Void) {
                guard let view = a.model.headerViews.allObjects.first(where: {
                  $0.window === a && $0.toolTip == title && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.intersection($0.visibleRect).isEmpty
                }) else {
                  DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { press(title, count: count, flags: flags, then: then) }
                  return
                }
                let box = view.convert(view.bounds.intersection(view.visibleRect), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                  a.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: box.midX, y: box.midY),
                    modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: a.windowNumber, context: nil, eventNumber: 10, clickCount: count, pressure: 1)!)
                }
                then()
              }
              @MainActor func openSelection() {
                a.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .function],
                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: a.windowNumber, context: nil,
                  characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125)!)
              }
              @MainActor func checkDiff() {
              press("Rail fixture", count: 2) {
                press("Alpha.kt", count: 1) {
                  precondition(a.model.patch == nil && a.model.changeSelection.paths == ["Alpha.kt"])
                  openSelection()
                  precondition(a.model.path == "Alpha.kt" && !a.model.changeListFocused)
                  press("Alpha.kt", count: 2) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    precondition(a.model.patch?.file.path == "Alpha.kt")
                    print("History selection, Command-Down and double-click diff OK")
                    app.terminate(nil)
                    }
                  }
                }
              }
              }
              let branch = "   aaa-test"
              railClick(148, fromTop: true)
              let workspace = a.model
              workspace.open(Hit(path: "Alpha.kt"))
              let original = workspace.editor.string
              precondition(workspace.visibleChanges["Alpha.kt"] == nil)
              workspace.editor.insertText("// draft", replacementRange: NSRange(location: 0, length: 0))
              workspace.open(Hit(path: "Second.kt"))
              precondition(!workspace.dirty && workspace.hasDrafts)
              let secondText = workspace.editor.string
              workspace.editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
              workspace.navigate(true)
              precondition(workspace.editor.string == "// draft" + original && workspace.drafts.count == 2)
              workspace.navigate(false)
              precondition(workspace.editor.string == "x" + secondText)
              workspace.editor.insertText("", replacementRange: NSRange(location: 0, length: 1))
              precondition(!workspace.dirty && workspace.drafts.count == 1)
              workspace.open(Hit(path: "Alpha.kt"))
              precondition(workspace.unsavedPath == "Alpha.kt")
              precondition(workspace.visibleChanges["Alpha.kt"] != nil)
              press("Alpha.kt", count: 1) {
                press("Second.kt", count: 1, flags: .command) {
                  precondition(workspace.changeSelection.paths == ["Alpha.kt", "Second.kt"])
                  precondition(workspace.commitDraft.paths.isEmpty && workspace.patch == nil)
                  openSelection()
                  precondition(workspace.session.tabs.contains("Second.kt") && workspace.dirty)
                  print("Multi-selection and Command-Down retained draft")
              let beforeDiff = workspace.request
              press("Alpha.kt", count: 2) {
                precondition(workspace.request > beforeDiff)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
                  precondition(workspace.patch?.data.lines?.first?.b?.last?.hasPrefix("// draft") == true, "request=\(workspace.request) prior=\(beforeDiff) status=\(workspace.status) patch=\(String(describing: workspace.patch))")
                  workspace.closeTab()
                  precondition(workspace.patch == nil && workspace.dirty && workspace.editor.string == "// draft" + original)
                  print("Local split diff retained unsaved editor contents")
              press("Select Alpha.kt", count: 1) {
                precondition(workspace.commitDraft.paths.contains("Alpha.kt"))
                let disk = try! String(contentsOfFile: workspace.root + "/Alpha.kt", encoding: .utf8)
                precondition(disk == original)
                workspace.editor.insertText("", replacementRange: NSRange(location: 0, length: 8))
                precondition(workspace.visibleChanges["Alpha.kt"] == nil)
                print("Live changes appeared and cleared without saving")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
              press("Select Second.kt", count: 1) {
                precondition(a.model.commitDraft.paths == ["Second.kt"])
                a.model.commitDraft.message = "Draft"
                railClick(66, fromTop: true)
                precondition(a.model.commitDraft.message == "Draft" && a.model.gitVisible)
                print("Commit panel selected file and retained draft")
              }
              }
              }
              press(branch, count: 1) {
                let row = a.model.headerViews.allObjects.first { $0.toolTip == branch }!
                let origin = row.convert(row.bounds, to: nil).origin
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                  precondition(row.window === a && row.convert(row.bounds, to: nil).origin == origin)
                  let divider = a.model.gitDivider!
                  let box = divider.convert(divider.bounds, to: nil)
                  let delta: CGFloat = divider.height + 40 < divider.maximum ? 40 : -40
                  let target = divider.height + delta
                  for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                    let y = box.midY + (type == .leftMouseDown ? 0 : delta * a.canvas.scale)
                    a.sendEvent(NSEvent.mouseEvent(with: type, location: NSPoint(x: box.midX, y: y),
                      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                      windowNumber: a.windowNumber, context: nil, eventNumber: 12, clickCount: 1, pressure: 1)!)
                  }
                  DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    precondition(abs(divider.height - target) < 1)
                    precondition(row.window === a)
                    print("Branch retained and Git divider resized")
                    checkDiff()
                  }
                }
              }
              }
              }
              }
              }
              return
            }
            let model = a.model
            let fixture = "private fun find() = 1\nfun caller() = find()\n"
            try! fixture.write(toFile: model.root + "/Second.kt", atomically: true, encoding: .utf8)
            model.open(Hit(path: "Second.kt", line: 1, column: 13))
            precondition(model.precise && model.kotlinState == "Kotlin LSP")
            delegate.command(menus.first { $0.keyEquivalent == "b" }!)
            @MainActor func checkUsages() {
              guard let picker = model.picker else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { checkUsages() }
                return
              }
              precondition(picker.mode == .usages && picker.symbols.map { $0.line } == [2])
              print("Private function usages in LSP mode OK")
              picker.close()
              model.toggleKotlin()
              precondition(!model.precise && model.kotlinPaused)
              model.toggleKotlin()
              precondition(model.precise && !model.kotlinPaused)
              app.terminate(nil)
            }
            checkUsages()
            }
          }
        }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 9) { fatalError("Test timed out") }
  }
  app.run()
}
SWIFT
swiftc Sources/[A-Z]*.swift "$tmp/main.swift" -o "$tmp/TabTest"
cd "$tmp"
./TabTest first
./TabTest second
