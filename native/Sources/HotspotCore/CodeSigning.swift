import Foundation
import Security

/// Code-signing lookups used to pin the app <-> helper XPC connection in both directions.
///
/// Rather than hardcoding a Team ID, each side pins the *designated requirement* of
/// the code shipped in the same bundle: the helper only accepts the app bundle that
/// contains it, and the app only talks to the helper binary it embeds. That works
/// for Developer ID / Apple Development signing (DR = identifier + certificate chain)
/// and for ad-hoc development builds (DR = exact cdhash).
public enum CodeSigning {
    public static func designatedRequirement(atPath path: String) -> String? {
        guard let code = staticCode(path) else { return nil }
        var req: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &req) == errSecSuccess, let req else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(req, [], &text) == errSecSuccess, let text else { return nil }
        return text as String
    }

    public static func teamIdentifier(atPath path: String) -> String? {
        guard let code = staticCode(path) else { return nil }
        return teamIdentifier(code)
    }

    /// Team ID of the running process, nil when ad-hoc signed.
    public static func ownTeamIdentifier() -> String? {
        var me: SecCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
        var s: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &s) == errSecSuccess, let s else { return nil }
        return teamIdentifier(s)
    }

    /// Requirement for a peer: its own bundle DR, plus identifier, plus team when we have one.
    public static func peerRequirement(designated: String, identifier: String, team: String?) -> String {
        var parts = ["(\(designated))", "identifier \"\(identifier)\""]
        if let team, team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil {
            parts.append("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"")
        }
        return parts.joined(separator: " and ")
    }

    /// Validates a requirement string compiles (used before handing it to NSXPCConnection).
    public static func isValidRequirement(_ text: String) -> Bool {
        var req: SecRequirement?
        return SecRequirementCreateWithString(text as CFString, [], &req) == errSecSuccess
    }

    private static func staticCode(_ path: String) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    private static func teamIdentifier(_ code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
