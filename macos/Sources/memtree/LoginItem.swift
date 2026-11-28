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
            return "Login items can only be registered when memtree is launched as Memtree.app. Run the app built with make app."
        }
    }
}
