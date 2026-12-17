import Carbon.HIToolbox

/// 전역 단축키. RegisterEventHotKey 는 손쉬운 사용 권한 없이 동작한다.
@MainActor
final class HotKey {
    private static var action: (() -> Void)?
    private var ref: EventHotKeyRef?

    /// 다른 앱이 이미 쓰고 있으면 nil
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        Self.action = action
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // C 콜백은 값을 캡처할 수 없어 static 으로 전달한다. 메인 스레드에서 불린다.
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { HotKey.action?() }
            return noErr
        }, 1, &type, nil, nil)
        let id = EventHotKeyID(signature: 0x494E_4B4F, id: 1)
        guard installed == noErr,
              RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref) == noErr
        else { return nil }
    }
}
