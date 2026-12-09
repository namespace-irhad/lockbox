import SwiftUI

struct TOTPCodeRow: View {
    private static let urgentSeconds = 3
    private static let warningSeconds = 7
    private static let copiesNextCodeBelowSeconds = 5

    let config: TOTPConfig
    let clipboard: ClipboardService
    let copyMark: ClipboardService.Mark
    let onCopy: (_ code: String, _ isNextCode: Bool) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let code = TOTP.code(config, at: context.date)
            let remaining = TOTP.secondsRemaining(config, at: context.date)
            let urgency = tint(secondsRemaining: remaining)
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(formatted(code))
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.35, bounce: 0.15), value: code)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { copy(at: context.date) }
                    .help("Double-click to copy")
                    .accessibilityAction(named: Text("Copy")) { copy(at: Date()) }
                CountdownRing(fraction: Double(remaining) / Double(config.period), tint: urgency)
                Text(verbatim: "\(remaining)s")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(remaining <= Self.warningSeconds ? urgency : .secondary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: remaining)
                CopyIconButton(clipboard: clipboard, mark: copyMark, help: "Copy Code", showsClearCountdown: false) {
                    copy(at: context.date)
                }
                Spacer()
            }
            .padding(.leading, FieldLayout.nameColumnWidth + 16)
        }
    }

    private func tint(secondsRemaining: Int) -> Color {
        if secondsRemaining <= Self.urgentSeconds { return Theme.production }
        if secondsRemaining <= Self.warningSeconds { return Theme.staging }
        return .accentColor
    }

    private func copy(at date: Date) {
        let copiesNextCode = TOTP.secondsRemaining(config, at: date) < Self.copiesNextCodeBelowSeconds
        let codeDate = copiesNextCode ? date.addingTimeInterval(Double(config.period)) : date
        onCopy(TOTP.code(config, at: codeDate), copiesNextCode)
    }

    private func formatted(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return code.prefix(3) + " " + code.suffix(3)
    }
}
