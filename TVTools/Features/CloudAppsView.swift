import SwiftUI

struct CloudAppsView: View {
    @EnvironmentObject private var manager: DeviceManager
    @EnvironmentObject private var state: InstallState

    @State private var items: [CloudItem] = []
    @State private var search = ""
    @State private var loading = true
    @State private var error: String?
    @State private var confirm: CloudItem?

    private var visible: [CloudItem] {
        search.isEmpty ? items : items.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.pkg.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("正在读云端软件库…").foregroundStyle(.secondary) }
            } else if visible.isEmpty {
                Text(items.isEmpty ? "云端软件库暂时是空的" : "没找到匹配的软件")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(visible) { item in
                    Button {
                        confirm = item
                    } label: {
                        HStack(spacing: 12) {
                            CloudIcon(path: item.icon, fallback: "app.badge",
                                      color: .blue, lib: "apps")
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).font(.subheadline.bold()).foregroundStyle(.primary)
                                Text("\(item.ver) · \(item.desc)")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "square.and.arrow.down").foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(state.running)
                }
            }
        }
        .navigationTitle("云端装软件")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜软件名或包名")
        .errorAlert($error)
        .task { await load() }
        .confirmationDialog("安装软件", isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }
        ), titleVisibility: .visible) {
            if let item = confirm {
                if item.apk.isEmpty, let url = CloudCatalog.externalURL(item.panUrl) {
                    Button("打开夸克网盘") {
                        confirm = nil
                        UIApplication.shared.open(url)
                    }
                } else {
                    Button("安装 \(item.name)") {
                        let target = item
                        confirm = nil
                        Task { await install(target) }
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let item = confirm {
                Text(item.apk.isEmpty
                     ? "大包走夸克网盘下载，按提示传到电视安装。\(item.desc)"
                     : "从云端下载并安装到电视。\(item.desc)")
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            items = try await CloudCatalog.fetch("apps")
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func install(_ item: CloudItem) async {
        guard manager.connection != nil else {
            self.error = "请先连接电视"
            return
        }
        state.begin()
        let installer = LauncherInstaller(manager: manager)
        installer.log = { s in self.state.log(s) }
        installer.progress = { p in self.state.progress = p }
        do {
            state.log("● 下载 \(item.name)")
            let apk = try await CloudCatalog.download("apps", item: item) { pct in
                Task { @MainActor in self.state.progress = pct }
            }
            state.log("● 推送安装到电视")
            let remote = "/data/local/tmp/cloud_" + UUID().uuidString.prefix(8) + ".apk"
            try await manager.sync { client in
                try client.push(from: apk, to: remote)
            }
            state.progress = 100
            state.log("● 正在安装")
            let out = try await manager.shell("pm install -r " + remote.shellQuoted)
            _ = try? await manager.shell("rm -f " + remote)
            if out.lowercased().contains("success") {
                state.log("✓ \(item.name) 安装完成")
            } else {
                state.log("✗ 安装失败：" + out.trimmed)
                self.error = out.trimmed
            }
        } catch {
            state.log("✗ 失败：" + error.localizedDescription)
            self.error = error.localizedDescription
        }
        state.end()
    }
}
