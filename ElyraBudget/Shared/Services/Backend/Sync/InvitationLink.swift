import Foundation

/// The link of an invitation. It only carries the code; joining is always
/// confirmed by the person.
enum InvitationLink {
    private static let host = "pasukistudio.de"
    private static let path = "/budget/join/"

    static func url(code: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = [URLQueryItem(name: "code", value: HouseholdInvitation.normalize(code))]
        return components.url!
    }

    /// The code of exactly the link built above, nil for anything else: another
    /// site, more or other parameters, a port, a name or password, a fragment.
    static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https",
              components.host?.lowercased() == host,
              components.port == nil,
              components.user == nil,
              components.password == nil,
              components.fragment == nil,
              components.percentEncodedPath == path,
              let query = components.percentEncodedQuery,
              query.hasPrefix("code=") else { return nil }
        let code = String(query.dropFirst("code=".count))
        // Only the characters of a code, so nothing is filtered away unnoticed.
        guard code.count == 12, HouseholdInvitation.normalize(code) == code else { return nil }
        return code
    }
}
