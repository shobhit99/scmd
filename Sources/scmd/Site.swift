import Foundation

/// A site scmd can search directly.
struct Site: Equatable {
    let name: String
    /// The search page, up to where the words go.
    let address: String

    static let google = Site(name: "Google", address: "https://www.google.com/search?q=")
    static let all = [
        google,
        Site(name: "YouTube", address: "https://www.youtube.com/results?search_query="),
        Site(name: "GitHub", address: "https://github.com/search?q="),
        Site(name: "Maps", address: "https://www.google.com/maps/search/"),
        Site(name: "Wikipedia", address: "https://en.wikipedia.org/w/index.php?search="),
        Site(name: "ChatGPT", address: "https://chatgpt.com/?q="),
    ]

    static func named(_ name: String) -> Site? { all.first { normalized($0.name) == normalized(name) } }

    func url(searching words: String) -> String {
        // `&` and `+` would change the address, so escape everything unusual.
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return address + (words.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
    }
}
