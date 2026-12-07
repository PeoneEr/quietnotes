import XCTest
import AppKit
@testable import QuietNotes

final class HotKeyComboTests: XCTestCase {
    func testDefaultComboDisplaysAsCommandShiftR() {
        XCTAssertEqual(HotKeyCombo.defaultCombo.displayString, "⇧⌘R")
    }

    func testDisplayStringOrdersModifiersControlOptionShiftCommand() {
        let combo = HotKeyCombo(
            keyCode: 0,
            modifierFlags: NSEvent.ModifierFlags([.control, .option, .shift, .command]).rawValue,
            displayCharacter: "A"
        )
        XCTAssertEqual(combo.displayString, "⌃⌥⇧⌘A")
    }

    func testModifiersRoundTripsThroughRawValue() {
        let combo = HotKeyCombo(keyCode: 15, modifierFlags: NSEvent.ModifierFlags.option.rawValue, displayCharacter: "R")
        XCTAssertEqual(combo.modifiers, .option)
    }
}

final class SettingsStoreHotKeyComboTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-hotkey-tests-\(UUID().uuidString)")!)
    }

    func testDefaultsToCommandShiftRWhenNothingConfigured() {
        let store = makeStore()
        XCTAssertEqual(store.hotKeyCombo, HotKeyCombo.defaultCombo)
    }

    func testPersistsAndReloadsAConfiguredCombo() {
        let store = makeStore()
        let combo = HotKeyCombo(keyCode: 1, modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue, displayCharacter: "S")
        store.hotKeyCombo = combo
        XCTAssertEqual(store.hotKeyCombo, combo)
    }

    func testFallsBackToDefaultOnCorruptStoredData() {
        let defaults = UserDefaults(suiteName: "quietnotes-hotkey-tests-\(UUID().uuidString)")!
        defaults.set(Data("not json".utf8), forKey: "globalHotKeyComboData")
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.hotKeyCombo, HotKeyCombo.defaultCombo)
    }
}

/// Covers `SettingsStore.notebookHotKeyCombo` — spec: realtime-notebook
/// "Manual panel toggle via hotkey". Mirrors `SettingsStoreHotKeyComboTests`
/// above exactly, for the separate storage key/default this field uses.
final class SettingsStoreNotebookHotKeyComboTests: XCTestCase {
    private func makeStore() -> SettingsStore {
        SettingsStore(defaults: UserDefaults(suiteName: "quietnotes-notebook-hotkey-tests-\(UUID().uuidString)")!)
    }

    func testDefaultsToOptionCommandNWhenNothingConfigured() {
        let store = makeStore()
        XCTAssertEqual(store.notebookHotKeyCombo, HotKeyCombo.defaultNotebookCombo)
    }

    func testPersistsAndReloadsAConfiguredCombo() {
        let store = makeStore()
        let combo = HotKeyCombo(keyCode: 1, modifierFlags: NSEvent.ModifierFlags([.control, .option]).rawValue, displayCharacter: "S")
        store.notebookHotKeyCombo = combo
        XCTAssertEqual(store.notebookHotKeyCombo, combo)
    }

    func testFallsBackToDefaultOnCorruptStoredData() {
        let defaults = UserDefaults(suiteName: "quietnotes-notebook-hotkey-tests-\(UUID().uuidString)")!
        defaults.set(Data("not json".utf8), forKey: "notebookHotKeyComboData")
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.notebookHotKeyCombo, HotKeyCombo.defaultNotebookCombo)
    }

    func testDoesNotCollideWithTheRecordingShortcutDefault() {
        XCTAssertNotEqual(HotKeyCombo.defaultNotebookCombo, HotKeyCombo.defaultCombo)
    }
}
