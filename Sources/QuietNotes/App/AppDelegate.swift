import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon / app switcher entry — this is a menu-bar-only
        // app (spec: menu-bar-control). Redundant with Info.plist's
        // LSUIElement in the packaged .app, but keeps `swift run`
        // behaving the same way during development.
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        // Ask once at launch so a completion/error banner (see
        // CompletionNotifier, wired from MenuBarController) isn't silently
        // dropped the first time a recording actually finishes.
        CompletionNotifier().requestAuthorization()
        menuBarController = MenuBarController()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the Settings window must not quit the app — the menu
        // bar item is the app's real lifetime anchor.
        false
    }

    /// Accessory-policy apps have no visible menu bar, but Cmd+C/V/X/A key
    /// equivalents still route through `NSApp.mainMenu` — with no main menu
    /// at all (the default for this app), Cmd+V never reaches the Settings
    /// window's SecureFields, even though right-click ▸ Paste works (that
    /// path calls the field editor's `paste:` directly, bypassing the menu
    /// system). This menu is never shown; it only exists to give the
    /// standard edit selectors a key-equivalent home. Fixes the "Cmd+V
    /// doesn't work in the API key fields" bug.
    private func installEditMenu() {
        let mainMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}
