import AppKit
import InkoverCore
import XCTest
@testable import Inkover

@MainActor
final class ShortcutTests: XCTestCase {
    private var suite = "inkover-shortcuts-\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        ShortcutStore.shared.resetAll()
    }

    private func framed() -> LoadedImage {
        let ctx = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 200, y: 200, width: 200, height: 200))
        return LoadedImage(image: ctx.makeImage()!, scale: 1)
    }

    private func editor() -> EditorWindowController {
        _ = NSApplication.shared
        UserDefaults.standard.set(false, forKey: Snapper.enabledKey)
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: Snapper.enabledKey) }
        let e = EditorWindowController(image: framed(), title: "test")
        e.canvas.pasteboard = NSPasteboard(name: .init("inkover-test-\(UUID().uuidString)"))
        return e
    }

    private func key(_ e: EditorWindowController, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        e.window!.firstResponder!.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: e.window!.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
    }

    func testDefaultsAndChanges() {
        let store = ShortcutStore(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(store.shortcut(for: .selectWholeRegion)?.label, "⌘A")
        XCTAssertEqual(store.shortcut(for: .selectAllAnnotations)?.label, "⌥⌘A")
        XCTAssertNil(store.shortcut(for: .fitAndCropWhole))
        // 고정된 키와 도구 키는 배정할 수 없다.
        XCTAssertEqual(store.conflict(Shortcut(8, .command), for: .fitAndCropWhole), .reserved("복사"))
        if case .reserved = store.conflict(Shortcut(0), for: .fitAndCropWhole) {} else { XCTFail("A 는 화살표 도구") }
        XCTAssertFalse(store.set(Shortcut(8, .command), for: .fitAndCropWhole))
        // 다른 명령의 키를 가져오면 그쪽은 비워진다.
        XCTAssertEqual(store.conflict(Shortcut(15, .command), for: .fitAndCropWhole), .taken(.rotateClockwise))
        XCTAssertTrue(store.set(Shortcut(15, .command), for: .fitAndCropWhole))
        XCTAssertNil(store.shortcut(for: .rotateClockwise))
        XCTAssertEqual(store.command(for: Shortcut(15, .command)), .fitAndCropWhole)
        // 다시 열어도 남아 있다.
        let reopened = ShortcutStore(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertEqual(reopened.shortcut(for: .fitAndCropWhole), Shortcut(15, .command))
        XCTAssertNil(reopened.shortcut(for: .rotateClockwise))
        reopened.resetAll()
        XCTAssertEqual(reopened.shortcut(for: .rotateClockwise), Shortcut(15, .command))
    }

    func testSelectWholeRegionAndAllAnnotations() {
        let e = editor()
        key(e, 7)
        // 흰 상자 안의 주석. 맞춤은 주석까지 포함한 결과를 기준으로 하므로 밖에 두면 결과가 달라진다.
        e.model.edit { $0.annotations = [Annotation(.redact, Span(CGRect(x: 250, y: 250, width: 30, height: 30)))] }
        e.canvas.selectAll(nil)
        XCTAssertEqual(e.model.region, CGRect(x: 0, y: 0, width: 600, height: 600))
        XCTAssertEqual(e.model.tool, .select)
        e.canvas.selectAllAnnotations(nil)
        XCTAssertNil(e.model.region)
        XCTAssertEqual(e.model.selection.count, 1)
        // ⌘A 다음 A 로 맞추고 ↩ 로 자른다.
        e.canvas.selectAll(nil)
        key(e, 0)
        XCTAssertEqual(e.model.region, CGRect(x: 200, y: 200, width: 200, height: 200))
        key(e, 36)
        XCTAssertEqual(e.model.visibleRect, CGRect(x: 200, y: 200, width: 200, height: 200))
    }

    func testWorkflows() throws {
        let e = editor()
        e.canvas.fitCropAndCopyWhole(nil)
        XCTAssertEqual(e.model.visibleRect, CGRect(x: 200, y: 200, width: 200, height: 200))
        let copied = try XCTUnwrap(LoadedImage(pasteboard: e.canvas.pasteboard))
        XCTAssertEqual([copied.image.width, copied.image.height], [200, 200])
        e.canvas.undo(nil)
        XCTAssertEqual(e.model.visibleRect.width, 600, "실행 취소 한 번에 돌아온다")
        // 맞출 곳이 없으면 아무것도 하지 않는다.
        e.canvas.fitAndCropWhole(nil)
        e.canvas.fitAndCropWhole(nil)
        let before = e.model.state
        e.canvas.fitAndCropWhole(nil)
        XCTAssertEqual(e.model.state, before)
        XCTAssertNil(e.model.region)
    }

    func testSingleKeyShortcutRunsInCanvasAndMenuKeysGoToMenu() throws {
        let e = editor()
        // G 는 비어 있는 키
        XCTAssertTrue(ShortcutStore.shared.set(Shortcut(5), for: .fitAndCropWhole))
        key(e, 5)
        XCTAssertEqual(e.model.visibleRect, CGRect(x: 200, y: 200, width: 200, height: 200))
        // ⌘ 가 들어간 단축키는 메뉴에 붙는다.
        ShortcutStore.shared.set(Shortcut(5, [.command, .option]), for: .fitCropAndCopyWhole)
        let menu = AppDelegate().makeMainMenu()
        let edit = try XCTUnwrap(menu.items.first { $0.title == "편집" }?.submenu)
        let whole = try XCTUnwrap(edit.items.first { $0.title == "영역 전체 선택" })
        XCTAssertEqual(whole.keyEquivalent, "a")
        XCTAssertEqual(whole.keyEquivalentModifierMask, .command)
        let workflows = try XCTUnwrap(edit.items.first { $0.title == "워크플로우" }?.submenu)
        let copy = try XCTUnwrap(workflows.items.first { $0.title == "전체에서 맞춰 자르고 복사" })
        XCTAssertEqual(copy.keyEquivalent, "g")
        XCTAssertEqual(copy.keyEquivalentModifierMask, [.command, .option])
        XCTAssertEqual(workflows.items.first { $0.title == "전체에서 맞춰 자르기" }?.keyEquivalent, "", "⌘ 없는 키는 메뉴에 넣지 않는다")
    }

    func testSnapshotSettings() throws {
        guard let dir = ProcessInfo.processInfo.environment["INKOVER_SNAPSHOT"] else { throw XCTSkip() }
        _ = NSApplication.shared
        ShortcutStore.shared.set(Shortcut(5, [.command, .option]), for: .fitCropAndCopyWhole)
        let window = ShortcutSettingsWindow().window!
        window.appearance = NSAppearance(named: .darkAqua)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let view = window.contentView!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("shortcut-settings.png"))
    }
}
