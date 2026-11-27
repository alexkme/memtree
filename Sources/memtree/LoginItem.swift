import AppKit
import ServiceManagement

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// 실패하면 사용자에게 보여줄 문장을 돌려준다.
    static func toggle() -> String? {
        do {
            if isEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            return nil
        } catch {
            return "로그인 항목은 앱 번들(Memtree.app)로 실행할 때만 등록할 수 있습니다. make app으로 만든 앱을 실행해 주세요."
        }
    }
}
