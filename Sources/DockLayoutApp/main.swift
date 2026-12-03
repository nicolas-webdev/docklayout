import AppKit

if CommandLine.arguments.contains("--debug-language") {
    print(L10n.current.language)
    print(L10n.text("language.menu"))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
