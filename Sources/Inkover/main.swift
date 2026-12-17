import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // delegate 는 약한 참조라 실행이 끝날 때까지 잡아 둔다.
    withExtendedLifetime(delegate) { app.run() }
}
