import MiniBeamCore
import SwiftUI

struct RootPopoverView: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .bottom) {
            DashboardView(store: store)
                .frame(width: MiniBeamTheme.popoverWidth)

            if !store.isMainWindowVisible, let toast = store.toastMessage {
                ToastPillView(message: toast)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: store.toastMessage)
    }
}
