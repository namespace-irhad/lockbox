import SwiftUI

struct BodyEditorSection: View {
    private enum RevealTarget {
        case body
    }

    let appState: AppState
    @ObservedObject var editor: EditorStore
    @ObservedObject var clipboard: ClipboardService
    let optionHeld: Bool
    let updatedAt: String?
    @StateObject private var reveal = TimedReveal<RevealTarget>()
    @State private var showingRaw = false
    @State private var derived = DerivedBody()
    @FocusState private var focused: Bool

    private var bodyLabel: String {
        editor.draft.secretType.bodyLabel
    }

    private var masked: Bool {
        editor.draft.bodyHidden && !reveal.isRevealed(.body) && !optionHeld && !focused
            && !editor.draft.body.isEmpty
    }

    private var maskedText: String {
        let keepNames = editor.draft.secretType == .envFile
        return editor.draft.body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { keepNames ? SecretMask.maskingValue(ofEnvLine: String($0)) : SecretMask.line(String($0)) }
            .joined(separator: "\n")
    }

    var body: some View {
        derived.refresh(type: editor.draft.secretType, body: editor.draft.body)
        let envVariables = derived.envVariables
        let publicKey = derived.publicKey
        return VStack(alignment: .leading, spacing: 8) {
            EditorSectionHeader(title: bodyLabel) {
                if envVariables != nil {
                    Toggle("Raw", isOn: $showingRaw)
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .help("Edit the file as text")
                }
                MoreMenu {
                    Toggle("Hidden by Default", isOn: $editor.draft.bodyHidden)
                }
            }

            EditorDetailRows(editor: editor)

            ZStack(alignment: .topLeading) {
                if let envVariables, !showingRaw, !focused {
                    EnvVariableRows(
                        variables: envVariables,
                        hidden: editor.draft.bodyHidden,
                        holdReveal: optionHeld,
                        clipboard: clipboard
                    ) { variable, key in
                        appState.copyText(variable.value, label: variable.name, mark: .variable(key))
                    }
                    .transition(.opacity)
                } else {
                    rawBody
                        .transition(.opacity)
                }
            }
            .animation(Motion.fade, value: showingRaw)

            if let publicKey {
                publicKeyRow(publicKey)
            }
        }
        .onChange(of: updatedAt) { _, _ in
            if editor.draft.bodyHidden {
                hide()
            }
        }
        .onChange(of: focused) { _, focused in
            reveal.setFocused(focused, on: .body)
        }
    }

    private var rawBody: some View {
        Group {
            if masked {
                maskedBody
            } else {
                PlaceholderTextEditor(
                    text: $editor.draft.body,
                    placeholder: editor.draft.secretType.bodyPlaceholder,
                    focus: $focused
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 220)
                .transition(.opacity)
            }
        }
        .animation(masked ? nil : Motion.fade, value: masked)
        .overlay(alignment: .topTrailing) {
            controls.padding(6)
        }
        .bezel()
    }

    private func publicKeyRow(_ key: SSHPublicKey) -> some View {
        HStack(spacing: 8) {
            Text("Fingerprint")
                .foregroundStyle(.secondary)
            Text(verbatim: key.fingerprint)
                .font(.system(.callout, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            Button("Copy Public Key") {
                appState.copyText(key.authorizedKey, label: String(localized: "Public key"))
            }
            .controlSize(.small)
        }
        .font(.callout)
    }

    private var maskedBody: some View {
        let copied = clipboard.justCopied(.body)
        return Text(maskedText)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineSpacing(2)
            .lineLimit(8)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(copied ? Color(nsColor: .selectedTextBackgroundColor) : .clear)
            )
            .animation(Motion.fade, value: copied)
            .padding(.horizontal, 9)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: copy)
            .help("Double-click to copy · eye to reveal")
            .accessibilityLabel(Text("\(bodyLabel), hidden"))
            .accessibilityAction(named: Text("Copy"), copy)
            .transition(.opacity)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if editor.draft.bodyHidden {
                RevealToggleButton(name: bodyLabel, revealed: !masked, action: toggleReveal)
            }
            CopyIconButton(clipboard: clipboard, mark: .body, help: "Copy \(bodyLabel)", action: copy)
        }
        .background(
            Color(nsColor: .textBackgroundColor).opacity(0.85),
            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
        )
    }

    private func copy() {
        appState.copyText(editor.draft.body, label: bodyLabel, mark: .body)
    }

    private func toggleReveal() {
        if masked {
            reveal.toggle(.body)
        } else {
            hide()
        }
    }

    private func hide() {
        reveal.hide()
        focused = false
    }
}

private final class DerivedBody {
    private var source: (type: SecretType, body: String)?
    private(set) var envVariables: [EditorField]?
    private(set) var publicKey: SSHPublicKey?

    func refresh(type: SecretType, body: String) {
        if let source, source.type == type, source.body == body { return }
        source = (type, body)
        envVariables = type == .envFile ? EnvFormat.parseStrict(body) : nil
        publicKey = type == .sshKey ? SSHPublicKey(openSSHPrivateKey: body) : nil
    }
}
