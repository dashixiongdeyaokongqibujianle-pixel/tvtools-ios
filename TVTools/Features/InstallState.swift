import SwiftUI
import Combine

/// 安装任务状态：日志行 + 进度，跨页面共享
@MainActor
final class InstallState: ObservableObject {
    @Published var lines: [String] = []
    @Published var progress: Int = 0
    @Published var running = false
    @Published var showLog = false

    func begin() {
        lines = []
        progress = 0
        running = true
        showLog = true
    }

    func log(_ s: String) {
        // 本类已 @MainActor；调用方若在后台线程，请用 Task { @MainActor in ... } 包一层
        lines.append(s)
        if lines.count > 300 { lines.removeFirst(lines.count - 300) }
    }

    func end() {
        running = false
        progress = 0
    }
}
