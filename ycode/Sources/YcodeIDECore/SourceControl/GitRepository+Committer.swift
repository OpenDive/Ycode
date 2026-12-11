import Foundation

extension GitRepository {
    /// The identity git records as the committer of the next commit: the
    /// configured `user.name` and `user.email`, or git's own fallback when
    /// they are unset (`git var GIT_COMMITTER_IDENT`, git's `git-var`
    /// documentation). Nil when git has no usable identity (an empty name,
    /// or `user.useConfigOnly` without one): git then refuses to commit.
    ///
    /// Commit mode's header shows this identity (P-133, `workflows-observed.md`
    /// §10: the committer's name and e-mail), so it never invents a name.
    public func committer() -> Author? {
        guard let line = try? git(["var", "GIT_COMMITTER_IDENT"]) else { return nil }
        return Self.parseIdent(line)
    }

    /// "Name <email> 1700000000 +0000" → name and e-mail.
    static func parseIdent(_ line: String) -> Author? {
        let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = s.firstIndex(of: "<"), let close = s[open...].firstIndex(of: ">") else { return nil }
        let name = s[..<open].trimmingCharacters(in: .whitespaces)
        let email = String(s[s.index(after: open)..<close])
        guard !name.isEmpty else { return nil }
        return Author(name: name, email: email)
    }
}
