import ServiceManagement
import XCTest
@testable import Inkover

final class LoginItemTests: XCTestCase {
    private final class FakeService: LoginService {
        var status: SMAppService.Status = .notFound
        var calls: [String] = []
        var failsToRegister = false
        func register() throws {
            calls.append("register")
            if failsToRegister { throw CocoaError(.featureUnsupported) }
            status = .enabled
        }
        func unregister() throws { calls.append("unregister"); status = .notRegistered }
    }

    private let service = FakeService()
    private let suite = "LoginItemTests"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private func item(_ identity: String) -> LoginItem {
        LoginItem(service: service, defaults: defaults, identity: identity)
    }

    override func setUp() { defaults.removePersistentDomain(forName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testDoesNothingUntilEnabled() throws {
        try item("v1").refresh()
        XCTAssertEqual(service.calls, [])
    }

    func testReregistersOnceAfterUpdate() throws {
        try item("v1").setEnabled(true)
        service.calls = []
        try item("v1").refresh()
        XCTAssertEqual(service.calls, [])
        try item("v2").refresh()
        XCTAssertEqual(service.calls, ["unregister", "register"])
        try item("v2").refresh()
        XCTAssertEqual(service.calls, ["unregister", "register"])
    }

    func testRetriesWhenReregistrationFails() throws {
        try item("v1").setEnabled(true)
        service.failsToRegister = true
        XCTAssertThrowsError(try item("v2").refresh())
        service.failsToRegister = false
        try item("v2").refresh()
        XCTAssertTrue(item("v2").isEnabled)
    }

    func testRespectsChoiceInSystemSettings() throws {
        // 같은 버전에서 꺼진 것을 본 뒤에는 업데이트해도 다시 켜지 않는다.
        try item("v1").setEnabled(true)
        service.status = .notRegistered
        try item("v1").refresh()
        service.calls = []
        try item("v2").refresh()
        XCTAssertEqual(service.calls, [])
        // 끈 직후 바로 업데이트한 경우
        try item("v2").setEnabled(true)
        service.status = .requiresApproval
        service.calls = []
        try item("v3").refresh()
        XCTAssertEqual(service.calls, [])
    }

    func testTurningOffStaysOffAfterUpdate() throws {
        try item("v1").setEnabled(true)
        try item("v1").setEnabled(false)
        service.calls = []
        try item("v2").refresh()
        XCTAssertEqual(service.calls, [])
    }
}
