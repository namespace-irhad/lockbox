import SwiftUI

struct PasswordGeneratorPopover: View {
    private static let weakBelowBits = 64
    private static let fairBelowBits = 96
    private static let fullMeterBits = 128.0

    let clipboard: ClipboardService
    let onUse: (String) -> Void
    let onCopy: (String) -> Void
    @AppStorage(PreferenceKey.generatorLength) private var length = 24
    @AppStorage(PreferenceKey.generatorUpper) private var upper = true
    @AppStorage(PreferenceKey.generatorDigits) private var digits = true
    @AppStorage(PreferenceKey.generatorSymbols) private var symbols = true
    @State private var password = ""

    private var entropyBits: Int {
        Int(generatedPasswordEntropyBits(
            length: UInt32(clamping: length),
            upper: upper,
            digits: digits,
            symbols: symbols
        ))
    }

    private static func tint(forBits bits: Int) -> Color {
        if bits < weakBelowBits { return Theme.production }
        if bits < fairBelowBits { return Theme.staging }
        return Theme.success
    }

    var body: some View {
        let entropyBits = entropyBits
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 6) {
                Text(password)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
                    .animation(Motion.pop, value: password)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onCopy(password) }
                    .help("Double-click to copy")
                CopyIconButton(clipboard: clipboard, mark: .generatedPassword) {
                    onCopy(password)
                }
                FieldIconButton(
                    systemName: "arrow.clockwise",
                    help: "Regenerate",
                    action: regenerate
                )
            }
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .padding(.vertical, 8)
            .bezel(cornerRadius: 6)

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: min(Double(entropyBits) / Self.fullMeterBits, 1))
                    .tint(Self.tint(forBits: entropyBits))
                Text("About \(entropyBits) bits")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(Motion.snap, value: entropyBits)
            }

            HStack(spacing: 8) {
                Text("Length")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: lengthBinding, in: VaultLimits.generatedPasswordLengths, step: 1)
                Text(verbatim: "\(length)")
                    .font(.caption.monospacedDigit())
                    .frame(width: 24, alignment: .trailing)
            }

            HStack(spacing: 14) {
                Toggle(isOn: $upper) { Text(verbatim: "A–Z") }
                Toggle(isOn: $digits) { Text(verbatim: "0–9") }
                Toggle(isOn: $symbols) { Text(verbatim: "!#$") }
                Spacer()
                Button("Use Password") {
                    onUse(password)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
        .padding(14)
        .frame(width: 340)
        .onAppear(perform: regenerate)
        .onChange(of: length) { _, _ in regenerate() }
        .onChange(of: upper) { _, _ in regenerate() }
        .onChange(of: digits) { _, _ in regenerate() }
        .onChange(of: symbols) { _, _ in regenerate() }
    }

    private var lengthBinding: Binding<Double> {
        Binding(
            get: { Double(length) },
            set: { length = Int($0) }
        )
    }

    private func regenerate() {
        password = generatePassword(
            length: UInt32(clamping: length),
            upper: upper,
            digits: digits,
            symbols: symbols
        )
    }
}
