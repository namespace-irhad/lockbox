import SwiftUI

struct TOTPCodeRow: View {
    private static let urgentSeconds = 3
    private static let warningSeconds = 7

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
                    .contentTransition(.numericText())
                    .animation(Motion.pop, value: code)
                    .drawingGroup()
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { copy(at: context.date) }
                    .help("Double-click to copy")
                    .accessibilityAction(named: Text("Copy")) { copy(at: Date()) }
                    .sized(like: formatted(String(repeating: "0", count: config.digits)))
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                CountdownRing(fraction: Double(remaining) / Double(config.period), tint: urgency)
                Text("\(remaining)s")
                    .foregroundStyle(remaining <= Self.warningSeconds ? urgency : .secondary)
                    .sized(like: "88s")
                    .font(.caption.monospacedDigit())
                CopyIconButton(clipboard: clipboard, mark: copyMark, help: "Copy Code", showsClearCountdown: false) {
                    copy(at: context.date)
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, FieldLayout.nameColumnWidth + 16)
    }

    private func tint(secondsRemaining: Int) -> Color {
        if secondsRemaining <= Self.urgentSeconds { return Theme.production }
        if secondsRemaining <= Self.warningSeconds { return Theme.staging }
        return .accentColor
    }

    private func copy(at date: Date) {
        let copy = TOTP.codeToCopy(config, at: date)
        onCopy(copy.code, copy.isNext)
    }

    private func formatted(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return code.prefix(3) + " " + code.suffix(3)
    }
}

private extension View {
    func sized(like template: String) -> some View {
        Text(verbatim: template)
            .hidden()
            .overlay(alignment: .leading) { self }
    }
}
