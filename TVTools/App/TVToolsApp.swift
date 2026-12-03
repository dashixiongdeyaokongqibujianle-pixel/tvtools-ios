import SwiftUI

@main
struct TVToolsApp: App {
    @StateObject private var manager = DeviceManager()
    @StateObject private var installState = InstallState()

    @MainActor init() {
        // 首次启动把 ADB key 名字改成工具专用，方便在电视授权弹窗里认出来
        if (UserDefaults.standard.string(forKey: "adbKeyName") ?? "").isEmpty {
            AdbKeyStore.shared.keyName = "tvtools@ios"
        }
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(manager)
                .environmentObject(installState)
        }
    }
}
