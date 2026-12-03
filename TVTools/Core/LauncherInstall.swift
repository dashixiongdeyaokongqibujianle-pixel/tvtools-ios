import Foundation

/// 一键装桌面的品牌参数。Aerial 和 Halo（Halo TV）共用同一套命令，只换包名/组件名。
/// Halo 是 Aerial 二次开发版，类名沿用 app.orchard.tv.*，但包名是 app.halotv.launcher。
struct LauncherSpec {
    let cloudId: String        // 云端 id 前缀：aerial / halotv
    let brand: String          // 日志里的名字
    let basePkg: String        // standard / guard 包名
    let litePkg: String        // lite 包名
    let mainBase: String       // standard 启动组件（pkg/comp）
    let mainLite: String       // lite 启动组件
    let guardSvc: String       // 无障碍守护组件
    let guardVc: String        // 云端版本码

    static let aerial = LauncherSpec(
        cloudId: "aerial", brand: "Aerial",
        basePkg: "app.orchard.tv", litePkg: "app.orchard.tv.lite",
        mainBase: "app.orchard.tv/app.orchard.tv.MainActivity",
        mainLite: "app.orchard.tv.lite/app.orchard.tv.lite.HomeActivity",
        guardSvc: "app.orchard.tv/app.orchard.tv.guard.HomeGuardService",
        guardVc: "146")

    static let halo = LauncherSpec(
        cloudId: "halotv", brand: "Halo",
        basePkg: "app.halotv.launcher", litePkg: "app.halotv.launcher.lite",
        mainBase: "app.halotv.launcher/app.orchard.tv.MainActivity",
        mainLite: "app.halotv.launcher.lite/app.orchard.tv.lite.HomeActivity",
        guardSvc: "app.halotv.launcher/app.orchard.tv.guard.HomeGuardService",
        guardVc: "315")
}

enum InstallError: LocalizedError {
    case noConnection
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noConnection: return "请先连接电视"
        case .failed(let m): return m
        }
    }
}

/// 一键装桌面的完整流程：体检 → 云端取包 → 推送安装 → 授权 → 设默认 → 开守护 → 主页键实测。
/// 命令 ladder 全部照搬安卓版（AerialCtl / MainActivity），没有自创。
@MainActor
final class LauncherInstaller {
    let manager: DeviceManager

    /// 每一步的中文日志，主线程回调
    var log: ((String) -> Void)?
    /// 传输进度 0-100
    var progress: ((Int) -> Void)?

    init(manager: DeviceManager) { self.manager = manager }

    private func say(_ s: String) { DispatchQueue.main.async { self.log?(s) } }

    // MARK: - 体检：按 Android 版本选版本
    private struct Probe {
        var sdk = 0
        var manufacturer = ""
        var model = ""
        var reason = ""
        var key = "standard"

        var line: String {
            "Android \(sdk > 0 ? "SDK \(sdk)" : "版本未知") · \(manufacturer) \(model)（\(reason)）"
        }
    }

    private func probe() async -> Probe {
        var p = Probe()
        func line(_ cmd: String) async -> String {
            (try? await manager.shell(cmd))?.trimmed ?? ""
        }
        let sdkStr = await line("getprop ro.build.version.sdk")
        p.sdk = Int(sdkStr) ?? 0
        p.manufacturer = await line("getprop ro.product.manufacturer")
        p.model = await line("getprop ro.product.model")

        let maker = (p.manufacturer + " " + p.model).lowercased()
        if p.sdk > 0 && p.sdk <= 19 {
            p.key = "lite"; p.reason = "Android 4.x 只能用 Lite"
        } else if maker.contains("tcl") || maker.contains("thunderbird") || maker.contains("雷鸟") {
            p.key = "guard"; p.reason = "TCL/雷鸟固件拒装声明桌面的包，用守护版"
        } else {
            p.key = "standard"; p.reason = "通用机型用完整版"
        }
        return p
    }

    // MARK: - 主流程
    func install(spec: LauncherSpec) async throws {
        guard manager.connection != nil else { throw InstallError.noConnection }

        say("● 装前体检")
        let p = await probe()
        say("  " + p.line)
        let variant = p.key
        let pkg = variant == "lite" ? spec.litePkg : spec.basePkg
        let comp = variant == "lite" ? spec.mainLite : spec.mainBase
        let name = spec.brand + (variant == "standard" ? " 完整版" : variant == "guard" ? " 守护版" : " Lite")
        say("→ 这台电视自动用：" + name)

        // 云端取包
        say("● 从云端取安装包")
        let items: [CloudItem]
        do {
            items = try await CloudCatalog.fetch("desktop")
        } catch {
            say("✗ 云端清单没拿到：" + error.localizedDescription)
            throw error
        }
        let id = "\(spec.cloudId)-\(variant)"
        guard let item = items.first(where: { $0.id == id }) else {
            throw CloudError.itemNotFound(id)
        }
        let apk: URL
        do {
            apk = try await CloudCatalog.download("desktop", item: item) { pct in
                Task { @MainActor in self.progress?(pct) }
            }
        } catch {
            say("✗ 安装包没拿到：" + error.localizedDescription)
            throw error
        }
        let mb = String(format: "%.2f", Double(item.size) / 1024 / 1024)
        say("  包大小 \(mb) MB，开始安装…")

        // 推送安装
        let remote = "/data/local/tmp/\(spec.cloudId)_app.apk"
        say("● 传输到电视")
        do {
            try await manager.sync { client in
                try client.push(from: apk, to: remote)
            }
        } catch {
            throw InstallError.failed("传输失败：" + error.localizedDescription)
        }
        progress?(100)
        say("● 正在安装（电视写入要等一会儿）")
        let out: String
        do {
            out = try await manager.shell("pm install -r " + remote.shellQuoted)
        } catch {
            throw InstallError.failed("安装失败：" + error.localizedDescription)
        }
        _ = try? await manager.shell("rm -f " + remote)

        var low = out.lowercased()
        // 签名冲突：卸掉旧包再装
        if low.contains("update_incompatible") || low.contains("signatures do not match")
            || low.contains("install_failed_inconsistent") {
            say("· 电视上有个不同来历的旧包，先卸掉再装（设置会重置）")
            let un = try? await manager.shell("pm uninstall " + pkg)
            if (un ?? "").lowercased().contains("success") {
                let retry = try? await manager.shell("pm install -r " + remote.shellQuoted)
                low = (retry ?? "").lowercased()
            }
        }
        guard low.contains("success") else {
            say("✗ 安装失败：" + out.trimmed)
            throw InstallError.failed(out.trimmed)
        }
        say("✓ 安装完成")

        // 授权 + 启动一次
        say("● 接管桌面")
        _ = try? await manager.shell("pm grant " + pkg + " android.permission.WRITE_SECURE_SETTINGS")
        _ = try? await manager.shell("am start -n " + comp)
        try? await Task.sleep(nanoseconds: 1_800_000_000)   // 等 1.8s，别让系统按 stopped 处理

        // 设默认桌面（命令梯子）
        _ = await setDefaultHome(pkg: pkg, comp: comp, sdk: p.sdk)

        // 按主页键实测
        say("· 按主页键实测…")
        _ = try? await manager.shell("input keyevent KEYCODE_HOME")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        let focus = (try? await manager.shell(
            "dumpsys activity activities | grep -E \"mResumedActivity|mFocusedActivity|topResumedActivity\" | head -1")) ?? ""
        if focus.contains(pkg) {
            say("✓ 桌面已接管：按主页键会回到「\(spec.brand)」")
        } else {
            // 没接管住 → 开自带守护兜底
            say("· 默认桌面没顶住，开桌面自带守护兜底…")
            _ = try? await manager.shell("settings put secure enabled_accessibility_services " + spec.guardSvc)
            _ = try? await manager.shell("settings put secure accessibility_enabled 1")
            say("→ 守护已开。仍不行就去电视「设置→默认应用→主屏幕」手选「\(spec.brand)」")
        }
        say("✓ 全部完成")
    }

    /// 设默认桌面：role(HOME) → cmd set-home-activity → pm，逐级试，读不到就交给主页键终验。
    /// 照搬 AerialCtl.setDefaultHome。
    private func setDefaultHome(pkg: String, comp: String, sdk: Int) async -> Bool {
        var cmds: [(String, String)] = []
        if sdk >= 30 || sdk == 0 {
            cmds.append(("cmd role add-role-holder --user 0 android.app.role.HOME " + pkg, "系统角色接口"))
        }
        if (sdk >= 24 || sdk == 0) && !comp.isEmpty {
            cmds.append(("cmd package set-home-activity " + comp, "cmd set-home-activity"))
            cmds.append(("cmd package set-home-activity --user 0 " + comp, "cmd（指定用户）"))
        }
        if !comp.isEmpty {
            cmds.append(("pm set-home-activity " + comp, "pm set-home-activity"))
        }
        if cmds.isEmpty {
            say("· 这台电视是 Android " + (sdk > 0 ? "SDK \(sdk)" : "老版本") + "，系统没有命令行改默认桌面的接口")
            return false
        }
        for (cmd, name) in cmds {
            let r = (try? await manager.shell(cmd)) ?? ""
            let l = r.lowercased()
            if l.contains("unknown") || l.contains("not found") || l.contains("usage")
                || l.contains("unrecognized") || l.contains("bad argument") { continue }
            if l.contains("exception") || l.contains("error:") {
                say("  \(name) → 被系统拒绝")
                continue
            }
            // 实测系统认谁当 HOME
            let home = (try? await manager.shell(
                "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME"))?.trimmed ?? ""
            if home.contains(pkg) {
                say("✓ 系统已登记「\(pkg)」为默认桌面（\(name)）")
                return true
            }
        }
        return false
    }
}
