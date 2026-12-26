import SwiftUI

/// 云端官方图标：优先显示官方 PNG，未加载出来时用 SF 符号 + 品牌色兜底
struct CloudIcon: View {
    let path: String
    let fallback: String
    let color: Color
    var lib: String = "desktop"

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(color)
            if let url = CloudCatalog.iconURL(path, lib: lib) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().padding(5)
                    default:
                        Image(systemName: fallback).font(.title2).foregroundStyle(.white)
                    }
                }
            } else {
                Image(systemName: fallback).font(.title2).foregroundStyle(.white)
            }
        }
        .frame(width: 46, height: 46)
    }
}

struct HomeView: View {
    @EnvironmentObject private var manager: DeviceManager
    @EnvironmentObject private var state: InstallState

    @AppStorage("tvHost") private var host = ""
    @AppStorage("tvPort") private var port = "5555"
    @State private var error: String?
    @State private var confirmInstall: LauncherSpec?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    connectionCard
                    if manager.connection != nil {
                        connectedDeviceCard
                        launcherSection
                        otherSection
                    } else {
                        connectHint
                    }
                    Spacer(minLength: 20)
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("TV桌面工具")
            .navigationBarTitleDisplayMode(.inline)
            .errorAlert($error)
            .confirmationDialog("确认安装", isPresented: Binding(
                get: { confirmInstall != nil },
                set: { if !$0 { confirmInstall = nil } }
            ), titleVisibility: .visible) {
                if let spec = confirmInstall {
                    Button("一键安装 \(spec.brand) 桌面") {
                        let target = spec
                        confirmInstall = nil
                        Task { await startInstall(target) }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("自动体检选版本，装完设默认桌面并开启内置守护。过程约 1-3 分钟，期间请保持 APP 在前台。")
            }
            .sheet(isPresented: $state.showLog) { LogView() }
        }
    }

    // MARK: - 顶部
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "tv.and.hifispeaker.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                Text("TV桌面工具")
                    .font(.title2.bold())
            }
            Text("给电视装纯净桌面、管应用。手机连电视走 ADB，不用电脑。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    // MARK: - 连接卡片
    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: manager.connection != nil ? "checkmark.circle.fill" : "wifi.slash")
                    .font(.title3)
                    .foregroundStyle(manager.connection != nil ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(manager.connection != nil ? "已连接电视" : "未连接")
                        .font(.headline)
                    Text(manager.connection != nil
                         ? manager.info.displayName + " · " + manager.endpoint
                         : (manager.status == .waitingAuthorization ? "请在电视上点「允许调试」" : "先连上电视才能用下面的功能"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if manager.status == .connecting || manager.status == .waitingAuthorization {
                    ProgressView()
                }
            }

            if manager.connection == nil {
                HStack(spacing: 8) {
                    TextField("电视 IP（如 192.168.1.100）", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    TextField("端口", text: $port)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 72)
                }
                Button {
                    Task { await connect() }
                } label: {
                    Label("连接电视", systemImage: "bolt.horizontal.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(host.trimmed.isEmpty || manager.status == .connecting || manager.status == .waitingAuthorization)

                if !manager.savedDevices.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(manager.savedDevices) { d in
                                Button(d.name) {
                                    Task { await connect(host: d.host, port: d.port) }
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            } else {
                Button(role: .destructive) {
                    manager.disconnect()
                } label: {
                    Label("断开连接", systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var connectedDeviceCard: some View {
        HStack(spacing: 16) {
            Label("Android \(manager.info.androidVersion)", systemImage: "tv")
            Label("SDK \(manager.info.sdk)", systemImage: "gearshape")
            if !manager.info.battery.isEmpty {
                Label("\(manager.info.battery)%", systemImage: "battery.100")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private var connectHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "tv.and.hifispeaker")
                .font(.system(size: 46))
                .foregroundStyle(.tertiary)
            Text("连上电视后，一键装桌面、管应用")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("电视需开启 ADB 调试；首次连接要在电视上点「允许」")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    // MARK: - 一键装桌面（五款，与安卓端同步）
    private var launcherSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("五款桌面一键装").font(.headline).padding(.horizontal, 4)

            ForEach(LauncherSpec.all, id: \.cloudId) { spec in
                launcherCard(
                    spec: spec,
                    icon: spec.icon,
                    fallback: fallbackIcon(spec.cloudId),
                    color: cardColor(spec.cloudId),
                    title: titleOf(spec),
                    subtitle: subtitleOf(spec)
                )
            }
        }
    }

    private func fallbackIcon(_ id: String) -> String {
        switch id {
        case "aerial": return "sparkles"
        case "halotv": return "hexagon"
        case "acplus": return "tv.and.hifispeaker.fill"
        case "quiettv": return "moon.fill"
        default: return "gamecontroller.fill"
        }
    }

    private func cardColor(_ id: String) -> Color {
        switch id {
        case "aerial": return .blue
        case "halotv": return .purple
        case "acplus": return .indigo
        case "quiettv": return .teal
        default: return .orange
        }
    }

    private func titleOf(_ spec: LauncherSpec) -> String {
        switch spec.cloudId {
        case "aerial": return "一键安装 Aerial 桌面（推荐）"
        case "halotv": return "一键安装 Halo 桌面"
        case "acplus": return "一键安装 AC+ TV 桌面"
        case "quiettv": return "一键安装 Quiet TV 桌面"
        default: return "一键安装 GenTV 桌面"
        }
    }

    private func subtitleOf(_ spec: LauncherSpec) -> String {
        switch spec.cloudId {
        case "aerial": return "自动体检选版本，装完设默认、开守护"
        case "halotv": return "和上面一样一键装，自动设默认、开守护"
        case "acplus": return "Apple TV 风格；锁桌面自动切 NoHome 守护版"
        case "quiettv": return "极简桌面无广告；装完自动设默认并开启内置守护"
        default: return "无广告桌面带防沉迷；装完自动设默认并开启内置守护"
        }
    }

    private func launcherCard(spec: LauncherSpec, icon: String, fallback: String, color: Color,
                              title: String, subtitle: String) -> some View {
        Button {
            confirmInstall = spec
        } label: {
            HStack(spacing: 14) {
                CloudIcon(path: icon, fallback: fallback, color: color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.bold()).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(state.running)
        .opacity(state.running ? 0.5 : 1)
    }

    // MARK: - 其它功能
    private var otherSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("其它").font(.headline).padding(.horizontal, 4)

            NavigationLink {
                CloudAppsView()
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.title2).foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("云端装软件").font(.subheadline.bold()).foregroundStyle(.primary)
                        Text("从云端软件库挑应用推送安装").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)

            Button {
                state.showLog = true
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title2).foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("查看日志").font(.subheadline.bold()).foregroundStyle(.primary)
                        Text("看安装每一步做了什么").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 动作
    private func connect() async {
        await connect(host: host, port: Int(port) ?? 5555)
    }

    private func connect(host h: String, port p: Int) async {
        do {
            try await manager.connect(host: h, port: p)
            self.host = h
            self.port = String(p)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func startInstall(_ spec: LauncherSpec) async {
        state.begin()
        let installer = LauncherInstaller(manager: manager)
        installer.log = { s in self.state.log(s) }
        installer.progress = { p in self.state.progress = p }
        do {
            try await installer.install(spec: spec)
        } catch {
            state.log("✗ 失败：" + error.localizedDescription)
            self.error = error.localizedDescription
        }
        state.end()
    }
}
