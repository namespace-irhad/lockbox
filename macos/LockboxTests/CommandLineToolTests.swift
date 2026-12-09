import Foundation
import Testing

final class CommandLineToolTests {
    private let directory: URL
    private let tool: CommandLineTool

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lockbox-tool-tests-\(UUID().uuidString)")
        let helpers = directory.appendingPathComponent("Lockbox.app/Contents/Helpers")
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        tool = CommandLineTool(
            helper: helpers.appendingPathComponent("lockbox"),
            link: directory.appendingPathComponent("usr/local/bin/lockbox")
        )
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func addHelper() throws {
        try Data("#!/bin/sh\n".utf8).write(to: tool.helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.helper.path)
    }

    @Test func aBuildWithoutTheHelperHasNothingToInstall() throws {
        #expect(!tool.isBundled)
        #expect(!tool.isInstalled)
        try addHelper()
        #expect(tool.isBundled)
        #expect(!tool.isInstalled)
    }

    @Test func installingLinksTheHelperAndCreatesTheFolder() throws {
        try addHelper()
        try tool.linkAsCurrentUser()
        #expect(tool.isInstalled)
        #expect(FileManager.default.isExecutableFile(atPath: tool.link.path))
    }

    @Test func installingReplacesALinkToAnotherBuild() throws {
        try addHelper()
        let bin = tool.link.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: tool.link,
            withDestinationURL: directory.appendingPathComponent("target/release/lockbox")
        )
        #expect(!tool.isInstalled)

        try tool.linkAsCurrentUser()
        #expect(tool.isInstalled)
        try tool.linkAsCurrentUser()
        #expect(tool.isInstalled)
    }

    @Test func installingNeverReplacesAFileOrFolderThatIsNotALink() throws {
        try addHelper()
        let bin = tool.link.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("another tool".utf8).write(to: tool.link)

        #expect(throws: CommandLineTool.InstallFailure.self) { try tool.requireInstallable() }
        #expect(throws: (any Error).self) { try tool.linkAsCurrentUser() }
        #expect(try Data(contentsOf: tool.link) == Data("another tool".utf8))

        try FileManager.default.removeItem(at: tool.link)
        try FileManager.default.createDirectory(at: tool.link, withIntermediateDirectories: true)
        #expect(throws: CommandLineTool.InstallFailure.self) { try tool.requireInstallable() }

        try FileManager.default.removeItem(at: tool.link)
        try tool.requireInstallable()
        try tool.linkAsCurrentUser()
        try tool.requireInstallable()
    }

    @Test func aTranslocatedAppIsNotLinked() {
        let translocated = CommandLineTool(
            helper: URL(fileURLWithPath: "/private/var/folders/xy/T/AppTranslocation/1234/d/Lockbox.app/Contents/Helpers/lockbox"),
            link: tool.link
        )
        #expect(throws: CommandLineTool.InstallFailure.self) { try translocated.requireInstallable() }
    }

    @Test func theAdministratorScriptQuotesItsPaths() {
        let tool = CommandLineTool(
            helper: URL(fileURLWithPath: "/Applications/My \"Apps\"/Lockbox.app/Contents/Helpers/lockbox"),
            link: URL(fileURLWithPath: "/usr/local/bin/lockbox")
        )
        #expect(tool.administratorScript == """
        do shell script "/bin/mkdir -p " & quoted form of "/usr/local/bin" \
        & " && /bin/ln -sfh " & quoted form of "/Applications/My \\"Apps\\"/Lockbox.app/Contents/Helpers/lockbox" \
        & " " & quoted form of "/usr/local/bin/lockbox" with administrator privileges
        """)
    }
}
