import AppKit
import InkoverCore

/// 닫은 편집을 메뉴 막대에서 다시 열 수 있게 한다.
@MainActor
enum RecentWork {
    static let enabledKey = "keepsRecentWork"
    /// 테스트는 다른 폴더를 쓴다.
    static var store = SessionStore.standard

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    static func save(_ editor: EditorWindowController) {
        guard isEnabled, !editor.isSaved else { return }
        editor.isSaved = true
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
