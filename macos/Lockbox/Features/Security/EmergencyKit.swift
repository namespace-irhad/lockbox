import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum EmergencyKit {
    @MainActor
    static func save(code: String, vaultPath: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Lockbox-Emergency-Kit.pdf"
        panel.allowedContentTypes = [.pdf]
        panel.message = String(localized: "The kit holds your recovery key in plain text. Avoid iCloud Drive and other synced folders.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !isSyncedLocation(url) || confirmSyncedLocation() else { return }

        let page = EmergencyKitPage(
            code: code,
            userName: NSFullUserName(),
            machineName: Host.current().localizedName ?? "",
            vaultPath: vaultPath,
            date: Date().formatted(date: .long, time: .omitted)
        )
        let pdf = NSMutableData()
        let renderer = ImageRenderer(content: page)
        renderer.render { _, draw in
            var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let consumer = CGDataConsumer(data: pdf as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
            else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }

        do {
            guard pdf.length > 0 else { throw CocoaError(.fileWriteUnknown) }
            let fm = FileManager.default
            let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
            guard fm.createFile(atPath: url.path, contents: pdf as Data, attributes: attributes)
            else { throw CocoaError(.fileWriteUnknown) }
            try fm.setAttributes(attributes, ofItemAtPath: url.path)
            let size = try fm.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            guard size > 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            MacAlerts.info(
                title: String(localized: "Emergency Kit Not Saved"),
                message: String(localized: "Lockbox could not write the file. Choose another location and try again.")
            )
        }
    }

    // Heuristic: iCloud Drive, File Provider folders (Dropbox, OneDrive, Google Drive),
    // and Desktop/Documents when iCloud syncs them.
    private static func isSyncedLocation(_ url: URL) -> Bool {
        let path = url.path
        if path.contains("/Library/Mobile Documents/") || path.contains("/Library/CloudStorage/") {
            return true
        }
        let folder = url.deletingLastPathComponent()
        let values = try? folder.resourceValues(forKeys: [.isUbiquitousItemKey])
        return values?.isUbiquitousItem == true
    }

    @MainActor
    private static func confirmSyncedLocation() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Save the Emergency Kit to a synced folder?")
        alert.informativeText = String(localized: "This folder looks like it syncs to the cloud. Anyone with access to that account could read your recovery key.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "Save Anyway"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return MacAlerts.present(alert) == .alertFirstButtonReturn
    }
}

private struct EmergencyKitPage: View {
    let code: String
    let userName: String
    let machineName: String
    let vaultPath: String
    let date: String

    private var codeLines: [String] {
        let groups = code.split(separator: "-").map(String.init)
        guard groups.count > 4 else { return [code] }
        let midpoint = (groups.count + 1) / 2
        return [
            groups.prefix(midpoint).joined(separator: "-"),
            groups.suffix(groups.count - midpoint).joined(separator: "-"),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
                .padding(.vertical, 20)
            Text("If you forget your master password, this recovery key is the only way back into your vault. Print this page and keep it somewhere safe. A drawer next to your Mac does not count.")
                .font(.system(size: 11))
                .foregroundStyle(Color(white: 0.35))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 24)
            recoverySection
                .padding(.bottom, 24)
            passwordSection
                .padding(.bottom, 24)
            detailsSection
            Spacer()
            footer
        }
        .padding(48)
        .frame(width: 595, height: 842, alignment: .top)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text("Lockbox Emergency Kit")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.black)
                Text("Created for \(userName) on \(date)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(white: 0.45))
            }
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Color(white: 0.45))
            .textCase(.uppercase)
    }

    private var recoverySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Recovery Key")
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(codeLines, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 19, weight: .medium, design: .monospaced))
                            .foregroundStyle(.black)
                    }
                    Text("Type it, or scan the code with a camera.")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(white: 0.45))
                        .padding(.top, 6)
                }
                Spacer()
                if let qr = QRCode.image(for: code) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 110, height: 110)
                }
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(white: 0.8), lineWidth: 1)
            )
        }
    }

    private var passwordSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Master Password")
            VStack(alignment: .leading, spacing: 8) {
                Rectangle()
                    .fill(Color(white: 0.7))
                    .frame(height: 1)
                    .padding(.top, 30)
                Text("You can write your master password here for a complete kit. Anyone holding this page can then open your vault, so store it accordingly.")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(white: 0.45))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(white: 0.8), lineWidth: 1)
            )
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Vault")
            VStack(alignment: .leading, spacing: 6) {
                detailRow("Vault file", value: vaultPath)
                detailRow("Mac", value: machineName)
                detailRow(
                    "App version",
                    value: Bundle.main.object(
                        forInfoDictionaryKey: "CFBundleShortVersionString"
                    ) as? String ?? "1.0"
                )
            }
        }
    }

    private func detailRow(_ title: LocalizedStringKey, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(white: 0.45))
                .frame(width: 90, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.black)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Where to keep this")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.black)
            Text("A safe deposit box, a home safe, or with documents like your passport. You can also give a copy to someone you trust. Lockbox keeps your vault only on this Mac, and no company can recover it for you.")
                .font(.system(size: 10))
                .foregroundStyle(Color(white: 0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
