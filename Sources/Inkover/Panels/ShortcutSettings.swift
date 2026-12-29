import AppKit
import SwiftUI

/// 단축키 설정 창
@MainActor
final class ShortcutSettingsWindow: NSWindowController {
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 660), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "단축키 설정"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ShortcutSettingsView(store: .shared, recorder: ShortcutRecorder(store: .shared)))
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

@MainActor
struct ShortcutSettingsView: View {
    @ObservedObject var store: ShortcutStore
    @ObservedObject var recorder: ShortcutRecorder

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Section("편집") { ForEach(AppCommand.allCases.filter { !$0.isWorkflow && !$0.isView }, content: row) }
                Section("워크플로우") { ForEach(AppCommand.allCases.filter(\.isWorkflow), content: row) }
                Section("보기") { ForEach(AppCommand.allCases.filter(\.isView), content: row) }
            }
            .formStyle(.grouped)
            HStack {
                Text(recorder.message ?? "칸을 누르고 키를 입력하세요. ⌫ 는 지우기, esc 는 취소.")
                    .font(.callout)
                    .foregroundStyle(recorder.message == nil ? .secondary : Color.orange)
                Spacer()
                Button("기본값으로") {
                    store.resetAll()
                    recorder.message = nil
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(width: 520, height: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { recorder.stop() }
    }

    private func row(_ command: AppCommand) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(command.title)
                if let detail = command.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button { recorder.start(command) } label: {
                Text(recorder.recording == command ? "키를 누르세요…" : store.shortcut(for: command)?.label ?? "없음")
                    .frame(minWidth: 110)
                    .foregroundStyle(recorder.recording == command ? Color.accentColor : store.shortcut(for: command) == nil ? .secondary : .primary)
            }
            .help("눌러서 단축키 바꾸기")
        }
    }
}

/// 단축키 칸이 키를 기다리는 상태. SwiftUI 의 @State 를 메서드에서 바꾸면 오래된 Swift 에서
/// "self is immutable" 로 빌드되지 않아 참조 타입에 둔다.
@MainActor
final class ShortcutRecorder: ObservableObject {
    let store: ShortcutStore
    /// 지금 키를 기다리는 명령
    @Published private(set) var recording: AppCommand?
    @Published var message: String?
    private var monitor: Any?

    init(store: ShortcutStore) { self.store = store }

    func start(_ command: AppCommand) {
        stop()
        recording = command
        message = nil
        // 창의 다른 단축키보다 먼저 받아야 하므로 이 앱의 키 입력을 가로챈다.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return nil
        }
    }

    private func handle(_ event: NSEvent) {
        guard let command = recording else { return }
        let flags = event.modifierFlags.intersection(Shortcut.relevant)
        if event.keyCode == 53, flags.isEmpty { return stop() }
        if event.keyCode == 51, flags.isEmpty {
            store.set(nil, for: command)
            return stop()
        }
        guard let shortcut = Shortcut(event: event) else {
            message = "이 키는 쓸 수 없습니다."
            return
        }
        switch store.conflict(shortcut, for: command) {
        case .reserved(let name):
            message = "\(shortcut.label) 는 \(name) 에 고정되어 있습니다."
            return
        case .taken(let other):
            store.set(shortcut, for: command)
            message = "\(shortcut.label) 를 \(other.title) 에서 옮겼습니다."
        case nil:
            store.set(shortcut, for: command)
        }
        stop(keepMessage: true)
    }

    func stop() { stop(keepMessage: false) }

    private func stop(keepMessage: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        if !keepMessage { message = nil }
    }
}

extension AppCommand {
    var isView: Bool { self == .toggleSnapping || self == .toggleContentSnapping }
}
