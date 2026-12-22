import AppKit
import InkoverCore

/// 닫은 편집을 메뉴 막대에서 다시 열 수 있게 한다.
@MainActor
enum RecentWork {
    static let enabledKey = "keepsRecentWork"
    /// 테스트는 다른 폴더를 쓴다.
    static var store = SessionStore.standard

    /// 원본 스크린샷이 디스크에 남으므로 기본으로 끈다.
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// 고친 것이 없으면 다시 열 것도 없으므로 저장하지 않는다. 최근 작업에서 연 창은 원래 항목을 바꿔 넣어 같은 작업이 겹치지 않게 한다.
    static func save(_ editor: EditorWindowController) {
        guard isEnabled, !editor.isSaved, editor.model.state != editor.initialState else { return }
        editor.isSaved = true
        if let entry = editor.restoredFrom { store.remove(entry) }
        do {
            try store.save(editor.model.renderer, state: editor.model.state, title: editor.title)
        } catch {
            NSLog("최근 작업을 저장하지 못했습니다: %@", "\(error)")
        }
    }

    /// 끄면 저장해 둔 것도 지운다.
    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        if !enabled { try? store.removeAll() }
    }
}
