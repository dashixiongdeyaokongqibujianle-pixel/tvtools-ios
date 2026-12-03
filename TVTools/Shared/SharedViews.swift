import SwiftUI

/// 统一的错误弹窗。HomeView / CloudAppsView 都用它。
private struct MessageAlert: ViewModifier {
    let title: String
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}

extension View {
    func errorAlert(_ message: Binding<String?>) -> some View {
        modifier(MessageAlert(title: "出错了", message: message))
    }

    func infoAlert(_ title: String, message: Binding<String?>) -> some View {
        modifier(MessageAlert(title: title, message: message))
    }
}
