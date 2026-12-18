import Foundation
import Security
import ServiceManagement

/// 로그인할 때 앱을 여는 설정.
/// Homebrew 는 버전마다 다른 폴더에 설치하므로 업데이트하면 등록이 지워진 앱을 가리킨다.
/// 그래서 앱이 바뀐 뒤 처음 켜질 때 다시 등록한다. (서명 조건은 scripts/bundle.sh 참고)
struct LoginItem {
    var service: LoginService = SMAppService.mainApp
    var defaults: UserDefaults = .standard
    var identity: String = currentIdentity()

    private static let wantedKey = "launchAtLogin"
    private static let identityKey = "launchAtLoginIdentity"

    var isEnabled: Bool { service.status == .enabled }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try service.register()
            defaults.set(identity, forKey: Self.identityKey)
        } else if service.status != .notRegistered, service.status != .notFound {
            try service.unregister()
        }
        defaults.set(enabled, forKey: Self.wantedKey)
    }

    /// 앱이 켜질 때 부른다.
    func refresh() throws {
        guard defaults.bool(forKey: Self.wantedKey) else { return }
        if defaults.string(forKey: Self.identityKey) == identity {
            // 같은 앱인데 꺼져 있으면 사용자가 시스템 설정에서 끈 것이므로 그 선택을 따른다.
            if !isEnabled { defaults.set(false, forKey: Self.wantedKey) }
            return
        }
        guard service.status != .requiresApproval else { return }
        // 이전 앱을 가리키는 등록이 남아 있을 수 있어 지우고 다시 등록한다. 없으면 실패해도 된다.
        try? service.unregister()
        try service.register()
        defaults.set(identity, forKey: Self.identityKey)
    }

    /// 설치 위치와 서명 값. 둘 중 하나라도 바뀌면 다른 앱으로 본다.
    private static func currentIdentity() -> String {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        SecCodeCopySelf([], &code)
        if let code { SecCodeCopyStaticCode(code, [], &staticCode) }
        if let staticCode { SecCodeCopySigningInformation(staticCode, [], &info) }
        let hash = (info as? [CFString: Any])?[kSecCodeInfoUnique] as? Data
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        return path + "#" + (hash?.map { String(format: "%02x", $0) }.joined() ?? "")
    }
}

protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}
