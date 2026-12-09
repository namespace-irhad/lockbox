import Foundation

enum CLIPeer {
    static func isSameUser(_ socket: Int32) -> Bool {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
              length == socklen_t(MemoryLayout<xucred>.size),
              credentials.cr_version == XUCRED_VERSION
        else {
            return false
        }
        return credentials.cr_uid == getuid()
    }

    static func executablePath(_ socket: Int32) -> String? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              length == socklen_t(MemoryLayout<audit_token_t>.size)
        else {
            return nil
        }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath_audittoken(&token, &path, UInt32(path.count)) > 0 else { return nil }
        return String(cString: path)
    }
}
