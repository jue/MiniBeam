import MiniBeamCore
import SwiftUI

struct OnboardingView: View {
    @Bindable var store: AppStore

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 12)

            AppBrandIcon(size: 52)

            VStack(spacing: 6) {
                Text("欢迎使用 MiniBeam")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("将远程服务器上的小程序编译产物实时镜像到本地 ~/MiniBeam 目录，方便微信开发者工具直接预览。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }

            Button {
                store.openProjectForm(.create)
            } label: {
                Text("开始配置首个项目")
                    .font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.top, 4)

            Spacer(minLength: 12)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 340)
    }
}
