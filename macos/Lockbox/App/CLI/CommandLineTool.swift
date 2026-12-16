import Foundation

struct CommandLineTool {
    static let bundled = CommandLineTool(
        helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lockbox"),
        link: URL(fileURLWithPath: "/usr/local/bin/lockbox")
    )

    struct InstallFailure: LocalizedError {
        let errorDescription: String?
    }

    private static let userCancelled = -128
    private static let translocationMarker = "/AppTranslocation/"

    let helper: URL
    let link: URL

    var isBundled: Bool {
        FileManager.default.isExecutableFile(atPath: helper.path)
    }

    var isInstalled: Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == helper.path
    }

    var linkFolder: String {
        link.deletingLastPathComponent().path
    }

    func install() throws {
        try requireInstallable()
        do {
            try linkAsCurrentUser()
        } catch {
            try linkAsAdministrator()
        }
    }

    func installReportingFailure() -> String? {
        do {
            try install()
            return nil
        } catch {
            let reason = (error as? LocalizedError)?.errorDescription ?? ""
            return String(localized: "Could not link lockbox into \(linkFolder). \(reason)")
        }
    }

    func requireInstallable() throws {
        if helper.path.contains(Self.translocationMarker) {
            throw InstallFailure(errorDescription: String(localized: "Lockbox is running from a temporary location. Move it to the Applications folder, open it again, then install."))
        }
        if let existing = linkedItemType, existing != .typeSymbolicLink {
            throw InstallFailure(errorDescription: String(localized: "\(link.path) already exists and is not a link. Move it away, then install again."))
        }
    }

    func linkAsCurrentUser() throws {
        let files = FileManager.default
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        if linkedItemType == .typeSymbolicLink {
            try files.removeItem(at: link)
        }
        try files.createSymbolicLink(at: link, withDestinationURL: helper)
    }

    var administratorScript: String {
        let directory = Self.appleScriptLiteral(link.deletingLastPathComponent().path)
        let helper = Self.appleScriptLiteral(helper.path)
        let link = Self.appleScriptLiteral(link.path)
        return "do shell script \"/bin/mkdir -p \" & quoted form of \(directory)"
            + " & \" && /bin/ln -sfh \" & quoted form of \(helper) & \" \" & quoted form of \(link)"
            + " with administrator privileges"
    }

    private var linkedItemType: FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: link.path))?[.type] as? FileAttributeType
    }

    private func linkAsAdministrator() throws {
        guard let script = NSAppleScript(source: administratorScript) else {
            throw InstallFailure(errorDescription: nil)
        }
        var failure: NSDictionary?
        script.executeAndReturnError(&failure)
        guard let failure, failure[NSAppleScript.errorNumber] as? Int != Self.userCancelled else { return }
        throw InstallFailure(errorDescription: failure[NSAppleScript.errorMessage] as? String)
    }

    private static func appleScriptLiteral(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
