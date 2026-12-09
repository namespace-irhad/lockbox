import SwiftUI

struct EditorSectionHeader<Icons: View>: View {
    let title: String
    @ViewBuilder var icons: () -> Icons

    var body: some View {
        HStack(spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
            Spacer()
            icons()
        }
        .frame(height: 22)
    }
}

extension EditorSectionHeader where Icons == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}
