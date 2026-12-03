import SwiftUI

struct LogView: View {
    @EnvironmentObject private var state: InstallState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if state.lines.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.text").font(.system(size: 40)).foregroundStyle(.tertiary)
                        Text("还没有日志").foregroundStyle(.secondary)
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(state.lines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 13, design: .monospaced))
                                        .foregroundStyle(color(for: line))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id("line")
                                }
                            }
                            .padding()
                        }
                        .onChange(of: state.lines.count) { _ in
                            withAnimation { proxy.scrollTo("line", anchor: .bottom) }
                        }
                    }
                }
            }
            .navigationTitle("安装日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !state.lines.isEmpty {
                        Button("复制") { copy() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if state.running {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(state.progress), total: 100)
                        Text("正在安装 · 请勿切到后台")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(.regularMaterial)
                }
            }
        }
    }

    private func color(for line: String) -> Color {
        if line.hasPrefix("✓") { return .green }
        if line.hasPrefix("✗") { return .red }
        if line.hasPrefix("●") { return .blue }
        if line.hasPrefix("·") || line.hasPrefix("→") { return .orange }
        return .primary
    }

    private func copy() {
        UIPasteboard.general.string = state.lines.joined(separator: "\n")
    }
}
