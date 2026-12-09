import Foundation

enum AppInfo {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let readmeURL = URL(string: "https://github.com/namespace-irhad/lockbox")!
    static let commandLineGuideURL = readmeURL.appending(path: "blob/HEAD/docs/CLI.md")
}
