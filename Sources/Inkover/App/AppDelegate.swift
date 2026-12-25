import AppKit
import Carbon.HIToolbox
import InkoverCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private var editors: [EditorWindowController] = []
    private var statusItem: NSStatusItem?
    private var hotKey: HotKey?
    private let loginItem = LoginItem()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        // 단축키를 바꾸면 메뉴를 다시 만들어 바로 반영한다.
        NotificationCenter.default.addObserver(forName: ShortcutStore.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { NSApp.mainMenu = self?.makeMainMenu() }
        }
        hotKey = HotKey(keyCode: kVK_ANSI_A, modifiers: controlKey | shiftKey | cmdKey) { [weak self] in
            self?.openClipboard(nil)
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "pencil.and.outline", accessibilityDescription: "Inkover")
        item.menu = makeStatusMenu()
        statusItem = item
        do { try loginItem.refresh() } catch { NSLog("로그인 항목을 다시 등록하지 못했습니다: %@", "\(error)") }
    }

    // MARK: 열기

    @objc func openClipboard(_ sender: Any?) {
        // 이미 연 이미지면 새 창 대신 그 창을 앞으로 가져온다.
        let count = NSPasteboard.general.changeCount
        if let editor = editors.first(where: { $0.pasteboardChangeCount == count }) {
            show(editor)
        } else {
            open(pasteboard: .general)
        }
    }

    private func open(pasteboard: NSPasteboard) {
        guard let image = LoadedImage(pasteboard: pasteboard) else {
            return notify("클립보드에 이미지가 없습니다.", "⌃⇧⌘4 로 화면을 캡처하면 클립보드에 저장됩니다.")
        }
        let editor = open(image, title: "클립보드 이미지")
        if pasteboard.name == .general { editor.pasteboardChangeCount = pasteboard.changeCount }
    }

    @objc func openDocument(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(open(file:)) }
    }

    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach(open(file:)) }

    private func open(file url: URL) {
        guard let data = try? Data(contentsOf: url), let image = LoadedImage(data: data) else {
            return notify("이미지를 열 수 없습니다.", url.lastPathComponent)
        }
        open(image, title: url.lastPathComponent)
    }

    @discardableResult
    private func open(_ image: LoadedImage, title: String, restoring restored: SessionStore.Restored? = nil) -> EditorWindowController {
        let editor = EditorWindowController(image: image, title: title, restoring: restored)
        editor.canvas.onOpenPasteboard = { [weak self] in self?.open(pasteboard: $0) }
        editor.canvas.onCopy = { [weak self, weak editor] in
            let count = NSPasteboard.general.changeCount
            self?.editors.forEach { if $0.pasteboardChangeCount == count { $0.pasteboardChangeCount = nil } }
            editor?.pasteboardChangeCount = count
        }
        editor.onClose = { [weak self] closed in
            guard let self else { return }
            RecentWork.save(closed)
            self.editors.removeAll { $0 === closed }
            if self.editors.isEmpty { NSApp.setActivationPolicy(.accessory) }
        }
        editors.append(editor)
        show(editor)
        return editor
    }

    private func show(_ editor: EditorWindowController) {
        // 편집 중에는 메뉴 막대와 ⌘Tab 에 나타나게 한다.
        NSApp.setActivationPolicy(.regular)
        editor.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func notify(_ message: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openClipboard(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        editors.forEach(RecentWork.save)
    }

    // MARK: 최근 작업

    /// 메뉴를 열 때마다 목록을 새로 만든다.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "최근 작업" else { return }
        menu.removeAllItems()
        let format = DateFormatter()
        format.dateFormat = "M월 d일 HH:mm"
        let entries = RecentWork.isEnabled ? RecentWork.store.entries() : []
        for entry in entries {
            let item = menu.addItem(withTitle: "\(entry.title) · \(format.string(from: entry.savedAt))", action: #selector(openRecent(_:)), keyEquivalent: "")
            item.representedObject = entry.url
            item.image = NSImage(contentsOf: entry.thumbnail)
        }
        if entries.isEmpty { menu.addItem(withTitle: "없음", action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        menu.addItem(withTitle: "최근 작업 보관", action: #selector(toggleRecentWork(_:)), keyEquivalent: "")
        // 목록에 안 보이는 저장분이 있을 수 있으므로 늘 지울 수 있게 한다.
        menu.addItem(withTitle: "모두 지우기", action: #selector(clearRecentWork(_:)), keyEquivalent: "")
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL,
              let entry = RecentWork.store.entries().first(where: { $0.url == url }),
              let restored = RecentWork.store.load(entry) else { return notify("최근 작업을 열 수 없습니다.", "") }
        open(restored.image, title: restored.title, restoring: restored)
    }

    @objc func toggleRecentWork(_ sender: Any?) { RecentWork.setEnabled(!RecentWork.isEnabled) }

    @objc func clearRecentWork(_ sender: Any?) { try? RecentWork.store.removeAll() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        editors.forEach { $0.canvas.commitText() }
        guard editors.contains(where: { $0.model.hasUnexportedEdits }) else { return .terminateNow }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "복사하거나 저장하지 않은 주석이 있습니다."
        alert.informativeText = RecentWork.isEnabled ? "메뉴 막대의 최근 작업에서 다시 열 수 있습니다." : "종료하면 주석이 사라집니다."
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "버리고 종료").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    @objc func toggleLoginItem(_ sender: Any?) {
        // 시스템 설정에서 끈 항목은 앱이 다시 켤 수 없다.
        if SMAppService.mainApp.status == .requiresApproval { return SMAppService.openSystemSettingsLoginItems() }
        do {
            try loginItem.setEnabled(!loginItem.isEnabled)
        } catch {
            // 0.1.0 을 로그인 항목에 직접 추가했다면 그 기록 때문에 거부된다. 지우면 풀린다.
            notify("자동 시작 설정을 바꾸지 못했습니다.",
                   "시스템 설정 > 일반 > 로그인 항목에 Inkover 가 이미 있으면 지운 뒤 다시 켜 주세요.\n\(error.localizedDescription)")
        }
    }

    @objc func toggleSelectionBox(_ sender: Any?) {
        let key = CanvasView.selectionBoxKey
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
        editors.forEach { $0.canvas.needsDisplay = true }
    }

    private var shortcutWindow: NSWindowController?

    @objc func showShortcutSettings(_ sender: Any?) {
        if shortcutWindow == nil { shortcutWindow = ShortcutSettingsWindow() }
        NSApp.setActivationPolicy(.regular)
        shortcutWindow?.showWindow(nil)
        shortcutWindow?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func toggleContentSnapping(_ sender: Any?) {
        UserDefaults.standard.set(!Snapper.snapsToContent, forKey: Snapper.contentKey)
    }

    @objc func toggleSnapping(_ sender: Any?) {
        let enabled = UserDefaults.standard.object(forKey: Snapper.enabledKey) as? Bool ?? true
        UserDefaults.standard.set(!enabled, forKey: Snapper.enabledKey)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleLoginItem(_:)) { item.state = loginItem.isEnabled ? .on : .off }
        if item.action == #selector(toggleRecentWork(_:)) { item.state = RecentWork.isEnabled ? .on : .off }
        if item.action == #selector(toggleContentSnapping(_:)) {
            item.state = Snapper.snapsToContent ? .on : .off
            // 전체 스냅이 꺼져 있으면 고를 수 없다.
            return Snapper.isEnabled
        }
        if item.action == #selector(toggleSnapping(_:)) {
            item.state = UserDefaults.standard.object(forKey: Snapper.enabledKey) as? Bool ?? true ? .on : .off
        }
        if item.action == #selector(toggleSelectionBox(_:)) {
            item.state = UserDefaults.standard.bool(forKey: CanvasView.selectionBoxKey) ? .on : .off
        }
        return true
    }

    // MARK: 메뉴

    private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        let open = menu.addItem(withTitle: "클립보드 이미지 열기", action: #selector(openClipboard(_:)), keyEquivalent: "")
        if hotKey != nil {
            open.keyEquivalent = "a"
            open.keyEquivalentModifierMask = [.control, .shift, .command]
        } else {
            menu.addItem(withTitle: "⌃⇧⌘A 는 다른 앱이 쓰고 있습니다", action: nil, keyEquivalent: "")
        }
        menu.addItem(withTitle: "파일 열기…", action: #selector(openDocument(_:)), keyEquivalent: "")
        let recent = NSMenu(title: "최근 작업")
        recent.delegate = self
        menu.addItem(withTitle: "최근 작업", action: nil, keyEquivalent: "").submenu = recent
        menu.addItem(.separator())
        menu.addItem(withTitle: "단축키 설정…", action: #selector(showShortcutSettings(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "로그인 시 자동 시작", action: #selector(toggleLoginItem(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Inkover 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    /// 편집 명령은 대상 없이 보내 응답 체인(글자 입력창 → 캔버스 → 창)이 처리하게 한다.
    func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            return item
        }
        /// 사용자가 정한 단축키를 붙인다. ⌘ 나 ⌃ 가 없는 단축키는 글자 입력과 겹치므로 메뉴에 넣지 않고 캔버스가 받는다.
        func command(_ c: AppCommand) -> NSMenuItem {
            let item = NSMenuItem(title: c.title, action: c.action, keyEquivalent: "")
            if let shortcut = ShortcutStore.shared.shortcut(for: c), shortcut.isMenuKey {
                item.keyEquivalent = shortcut.keyEquivalent
                item.keyEquivalentModifierMask = shortcut.flags
            }
            return item
        }
        let workflows = NSMenuItem(title: "워크플로우", action: nil, keyEquivalent: "")
        workflows.submenu = NSMenu(title: "워크플로우")
        for c in AppCommand.allCases where c.isWorkflow { workflows.submenu?.addItem(command(c)) }
        submenu("Inkover", [
            item("Inkover 정보", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            .separator(),
            item("단축키 설정…", #selector(showShortcutSettings(_:)), ","),
            .separator(),
            item("Inkover 가리기", #selector(NSApplication.hide(_:)), "h"),
            item("Inkover 종료", #selector(NSApplication.terminate(_:)), "q"),
        ])
        submenu("파일", [
            item("열기…", #selector(openDocument(_:)), "o"),
            item("PNG 로 저장…", #selector(EditorWindowController.saveDocument(_:)), "s"),
            item("전후 비교 GIF 로 저장…", #selector(EditorWindowController.saveBeforeAfterGIF(_:)), ""),
            .separator(),
            item("닫기", #selector(NSWindow.performClose(_:)), "w"),
        ])
        submenu("편집", [
            item("실행 취소", #selector(CanvasView.undo(_:)), "z"),
            item("다시 실행", #selector(CanvasView.redo(_:)), "z", [.command, .shift]),
            .separator(),
            item("오려두기", #selector(NSText.cut(_:)), "x"),
            item("복사", #selector(NSText.copy(_:)), "c"),
            item("붙여넣기", #selector(NSText.paste(_:)), "v"),
            item("옆에 붙이기", #selector(CanvasView.pasteBeside(_:)), "v", [.command, .option]),
            command(.selectWholeRegion),
            command(.selectAllAnnotations),
            item("복제", #selector(CanvasView.duplicate(_:)), "d"),
            .separator(),
            item("자르기 되돌리기", #selector(CanvasView.resetCrop(_:)), ""),
            command(.rasterize),
            .separator(),
            command(.rotateClockwise),
            command(.rotateCounterclockwise),
            .separator(),
            workflows,
        ])
        submenu("보기", [
            item("확대", #selector(CanvasView.zoomIn(_:)), "="),
            item("축소", #selector(CanvasView.zoomOut(_:)), "-"),
            item("실제 크기", #selector(CanvasView.actualSize(_:)), "0"),
            item("창에 맞추기", #selector(CanvasView.fitToWindow(_:)), "9"),
            .separator(),
            item("배경 (K)", #selector(CanvasView.toggleBackdrop(_:)), ""),
            command(.toggleSnapping),
            command(.toggleContentSnapping),
            item("선택 상자 표시", #selector(toggleSelectionBox(_:)), ""),
        ])
        return main
    }
}
