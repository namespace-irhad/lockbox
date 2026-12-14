import SwiftUI

struct SubmitButton: View {
    let title: String
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(title)
            }
            .animation(Motion.snap, value: isBusy)
        }
        .prominentButtonStyle()
        .keyboardShortcut(.defaultAction)
    }
}
