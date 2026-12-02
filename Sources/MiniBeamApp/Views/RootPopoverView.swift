import MiniBeamCore
import SwiftUI

struct RootPopoverView: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch store.route {
                case .dashboard:
                    DashboardView(store: store)
                case .projectForm(let mode):
                    ProjectFormView(store: store, mode: mode)
                case .settings:
                    SettingsView(store: store)
                case .logs:
                    LogDrawerView(store: store)
                case .onboarding:
                    OnboardingView(store: store)
                }
            }
            .frame(width: MiniBeamTheme.popoverWidth)
            .frame(minHeight: 340, maxHeight: 610)

            if let toast = store.toastMessage {
                toastPill(toast)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: store.route)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: store.toastMessage)
        .alert("需要开启微信开发者工具服务端口", isPresented: $store.showWeChatPortGuide) {
            Button("打开微信开发者工具") {
                store.openWeChatDevToolsApp()
            }
            Button("我知道了", role: .cancel) {}
        } message: {
            Text("微信开发者工具 CLI 返回服务端口未开启。\n\n请打开微信开发者工具，依次进入：\n「设置」→「安全设置」→ 开启「服务端口」，然后再试。")
        }
    }

    private func toastPill(_ message: String) -> some View {
        let isWarning = message.contains("失败")
            || message.contains("异常")
            || message.contains("不可用")
            || message.contains("未找到")
            || message.contains("未在")

        return HStack(spacing: 6) {
            Image(systemName: isWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isWarning ? Color.orange : Color.green)

            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7.5)
        .background(
            Capsule()
                .fill(Color(nsColor: .black).opacity(0.84))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
        )
    }
}
