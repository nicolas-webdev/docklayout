// Plays the README demo: the app's own menu and switching code, with made-up
// layouts and an in-memory Dock drawn in a window. Nothing here reads or
// changes the real Dock. It films its own windows and can't see any others.
// Run by scripts/record-demo.sh, on CI only.
import AppKit
import DockLayoutCore
import ScreenCaptureKit

guard ProcessInfo.processInfo.environment["CI"] == "true", CommandLine.arguments.count == 2 else {
    print("error: run scripts/record-demo.sh on a CI runner")
    exit(1)
}

final class MemoryDock: DockBackend {
    var layout: Layout = [:]
    var changed: (Layout) -> Void = { _ in }
    func readLayout() throws -> Layout { layout }
    func apply(_ layout: Layout) throws {
        self.layout = layout
        DispatchQueue.main.async { self.changed(layout) }
    }
    func restart() throws {}
}

func layout(_ apps: [String], folder: Bool) -> Layout {
    let tiles = apps.map { name -> [String: Any] in
        guard name != "|" else { return ["tile-type": "spacer-tile"] }
        let url = URL(fileURLWithPath: "/System/Applications/\(name).app").absoluteString
        let data: [String: Any] = ["file-label": name, "file-data": ["_CFURLString": url, "_CFURLStringType": 15] as [String: Any]]
        return ["tile-type": "file-tile", "tile-data": data]
    }
    let projects: [String: Any] = ["tile-type": "directory-tile", "tile-data": ["file-label": "Projects"]]
    return ["persistent-apps": tiles, "persistent-others": folder ? [projects] : []]
}

let store = LayoutStore(baseDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)"))
let dock = MemoryDock()
let full = layout(["Mail", "Calendar", "Contacts", "Reminders", "|", "Notes", "Freeform", "Maps", "|", "Music", "Podcasts", "Books"], folder: true)
try store.write(full, as: "Full")
try store.write(layout(["Notes", "Calendar", "|", "Music"], folder: false), as: "Focus")
try store.write(layout(["Mail", "Calendar", "Notes", "Maps", "Music"], folder: true), as: "Compact")
dock.layout = full

NSApplication.shared.setActivationPolicy(.accessory)
let delegate = AppDelegate(layouts: DockLayouts(store: store, dock: dock))
delegate.inform = { title, body in print("error: \(title): \(body)"); exit(1) }
let menu = NSMenu()
menu.autoenablesItems = false
menu.delegate = delegate

let size = NSSize(width: 720, height: 500)
let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
window.level = .floating
window.backgroundColor = NSColor(srgbRed: 0.16, green: 0.32, blue: 0.36, alpha: 1)
window.center()
let root = window.contentView!

let caption = NSTextField(labelWithString: "Demo build: made-up layouts and an in-memory Dock")
caption.font = .systemFont(ofSize: 13)
caption.textColor = .white
caption.frame = NSRect(x: 24, y: size.height - 41, width: 500, height: 18)
root.addSubview(caption)

/// The saved layout that matches the in-memory Dock, as the app works it out.
let active = NSTextField(labelWithString: "")
active.font = .systemFont(ofSize: 40, weight: .semibold)
active.textColor = .white
active.frame = NSRect(x: 22, y: size.height - 100, width: 400, height: 50)
root.addSubview(active)

final class Opener: NSObject {
    @objc func open(_ sender: NSButton) {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -6), in: sender)
    }
}
let opener = Opener()
let button = NSButton(image: StatusIcon.make(), target: opener, action: #selector(Opener.open))
button.isBordered = false
button.contentTintColor = .white
button.frame = NSRect(x: 440, y: size.height - 46, width: 28, height: 28)
root.addSubview(button)

let shelf = NSStackView()
shelf.spacing = 8
shelf.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
shelf.wantsLayer = true
shelf.layer?.backgroundColor = NSColor(white: 1, alpha: 0.28).cgColor
shelf.layer?.cornerRadius = 18
shelf.translatesAutoresizingMaskIntoConstraints = false
root.addSubview(shelf)
NSLayoutConstraint.activate([
    shelf.centerXAnchor.constraint(equalTo: root.centerXAnchor),
    shelf.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
    shelf.heightAnchor.constraint(equalToConstant: 64),
])

func fixed(_ view: NSView, width: CGFloat, height: CGFloat) -> NSView {
    view.widthAnchor.constraint(equalToConstant: width).isActive = true
    view.heightAnchor.constraint(equalToConstant: height).isActive = true
    return view
}

func draw(_ layout: Layout) {
    active.stringValue = store.names(matching: layout).joined(separator: ", ")
    shelf.arrangedSubviews.forEach { $0.removeFromSuperview() }
    let preview = LayoutPreview(layout)
    for item in preview.apps {
        if item.kind == .spacer {
            shelf.addArrangedSubview(fixed(NSView(), width: 16, height: 46))
        } else {
            guard let path = item.location?.path, !item.isMissing else { print("error: no \(item.label) here"); exit(1) }
            let icon = NSWorkspace.shared.icon(forFile: path)
            icon.size = NSSize(width: 46, height: 46)
            shelf.addArrangedSubview(fixed(NSImageView(image: icon), width: 46, height: 46))
        }
    }
    if !preview.others.isEmpty {
        let line = NSBox()
        line.boxType = .custom
        line.borderWidth = 0
        line.fillColor = NSColor(white: 1, alpha: 0.5)
        shelf.addArrangedSubview(fixed(line, width: 1, height: 44))
        let icon = NSWorkspace.shared.icon(for: .folder)
        icon.size = NSSize(width: 46, height: 46)
        shelf.addArrangedSubview(fixed(NSImageView(image: icon), width: 46, height: 46))
    }
}
dock.changed = draw
draw(full)

/// Films this process's windows, menus included. `currentProcess` offers nothing
/// else, which is why it needs no screen recording permission.
@MainActor final class Recorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    private var stream: SCStream?

    nonisolated override init() { super.init() }

    func start(_ file: String) async throws {
        let content = try await SCShareableContent.currentProcess
        guard let display = content.displays.first, content.windows.contains(where: { Int($0.windowID) == window.windowNumber }),
              let me = content.applications.first(where: { $0.processID == getpid() })
        else { throw CocoaError(.featureUnsupported) }
        let filter = SCContentFilter(display: display, including: [me], exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(
            x: window.frame.minX, y: NSScreen.screens[0].frame.height - window.frame.maxY, width: size.width, height: size.height
        )
        configuration.width = Int(size.width * 2)
        configuration.height = Int(size.height * 2)
        configuration.showsCursor = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let output = SCRecordingOutputConfiguration()
        output.outputURL = URL(fileURLWithPath: file)
        output.outputFileType = .mov
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: output, delegate: self))
        try await stream.startCapture()
        self.stream = stream
    }

    func finish() {
        Task {
            do { try await stream?.stopCapture() } catch { print("error: \(error)"); exit(1) }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { print("done"); exit(0) }
    nonisolated func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) { print("error: \(error)"); exit(1) }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) { print("error: \(error)"); exit(1) }
}
let recorder = Recorder()

func press(_ code: UInt16, _ characters: String) {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )!
        NSApp.postEvent(event, atStart: false)
    }
}
let down = { press(125, "\u{F701}") }
let enter = { press(36, "\r") }
let escape = { press(53, "\u{1b}") }
let open = { button.performClick(nil) }
func expectActive(_ name: String) -> () -> Void {
    {
        guard delegate.busy == false, store.names(matching: dock.layout) == [name] else {
            print("error: the Dock isn't \(name)")
            exit(1)
        }
        print("Dock: \(name)")
    }
}

// Full → Focus → Undo, in about 20 seconds.
let steps: [(TimeInterval, () -> Void)] = [
    (2.5, open), (1.4, down), (0.7, down), (1.0, enter), (0.8, expectActive("Focus")),
    (2.4, open), (1.2, down), (0.4, down), (0.4, down), (0.4, down), (0.4, down), (1.1, enter), (0.8, expectActive("Full")),
    (2.0, open), (2.4, escape), (1.0, { MainActor.assumeIsolated { recorder.finish() } }),
]

window.makeKeyAndOrderFront(nil)
NSApp.activate(ignoringOtherApps: true)
Task { @MainActor in
    do {
        try await Task.sleep(for: .seconds(4)) // app icons load in the background
        try await recorder.start(CommandLine.arguments[1])
    } catch {
        print("error: can't film the demo: \(error)")
        exit(1)
    }
    var at: TimeInterval = 0
    for (wait, action) in steps {
        at += wait
        RunLoop.main.add(Timer(timeInterval: at, repeats: false) { _ in action() }, forMode: .common)
    }
}
NSApp.run()
