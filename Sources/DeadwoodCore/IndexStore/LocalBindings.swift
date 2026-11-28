internal import AemiRegex

/// The names that a stretch of Swift source binds itself: locals, pattern variables, closure parameters, loop variables and the
/// names the language supplies. The syntax facts declare parameters and some locals but not an optional binding
/// (`guard let device = …`), a `case let` pattern or a closure's parameters, and the index records no use of any local. A name
/// bound here that is also a member's name (`device`) is the local wherever the source writes it bare, so it is not a use of the
/// member the index could have lost.
///
/// This reads text, not a syntax tree, and errs towards finding a binding: a name bound in one place and used as a member in
/// another of the same declaration is taken as bound. What that costs is a use that is not recovered, never one that is invented.
///
/// The patterns run on AemiRegex (linear-time), compiled once per value: an analysis makes one and asks it for every declaration.
/// Compiling `Regex` literals for every declaration took most of an index-backed run. They are not `static let`: a pattern lives
/// in a multi-payload enum, whose tagged pointer LeakSanitizer cannot follow, so a pattern kept until exit reads as a leak.
struct LocalBindings {
    /// The bound names in `text`, with patterns compiled for this call alone.
    static func names(in text: String) -> Set<String> { LocalBindings().names(in: text) }

    /// The bound names in `text`.
    func names(in text: String) -> Set<String> {
        var names = Set<String>()
        func add(_ list: Substring) {
            for part in list.split(separator: ",") {
                var piece = trimmed(part)
                if let colon = piece.firstIndex(of: ":") {
                    // `external internal: Type` (a parameter) binds `internal`; `label: let name` (a pattern) binds `name`.
                    let head = trimmed(piece[..<colon])
                    let tail = trimmed(piece[piece.index(after: colon)...])
                    piece =
                        tail.hasPrefix("let ") || tail.hasPrefix("var ")
                        ? tail : (head.split(separator: " ").last ?? head)
                }
                for word in piece.split(whereSeparator: { !isIdentifierCharacter($0) }) {
                    let name = String(word)
                    if name != "let", name != "var", name != "_", isIdentifier(name) { names.insert(name) }
                }
            }
        }
        /// Group `group` of each match of `pattern`.
        func each(_ pattern: Pattern, _ groups: [Int], _ body: (Substring) -> Void) {
            pattern.forEachMatch(in: text) { match in
                for group in groups {
                    if let range = match.range(ofGroup: group, in: text) { body(text[range]) }
                }
                return true
            }
        }
        // Each pattern needs a word the text may not have at all: a search for it is far cheaper than a match.
        if text.contains("let") || text.contains("var") {
            each(singleBinding, [1]) { names.insert(String($0)) }
            each(tupleBinding, [1], add)
            each(casePattern, [1], add)
        }
        if text.contains("{"), text.contains("in") { each(closureParameters, [1, 2], add) }
        if text.contains("for") { each(loopVariable, [1, 2], add) }
        if text.contains("catch") { names.insert("error") }
        if text.contains("didSet") { names.insert("oldValue") }
        if text.contains("willSet") || text.contains("set {") || text.contains("set(") { names.insert("newValue") }
        return names
    }

    // `let x`, `var x`, `if let x`, `guard let x`, `case let x`.
    private let singleBinding = compiled(#"\b(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)"#)
    // `let (a, b)`.
    private let tupleBinding = compiled(#"\b(?:let|var)\s*\(([^()]*)\)"#)
    // `case let .found(a, b)`: the bindings follow the pattern.
    private let casePattern = compiled(#"\b(?:let|var)\s+\.?[A-Za-z_][A-Za-z0-9_.]*\(([^()]*)\)"#)
    // `{ a, b in`, `{ [weak self] (a, b) in`.
    private let closureParameters = compiled(
        #"\{\s*(?:\[[^\]]*\]\s*)?(?:\(([^()]*)\)|([A-Za-z_][A-Za-z0-9_]*(?:\s*,\s*[A-Za-z_][A-Za-z0-9_]*)*))\s*(?:->\s*[^{}]*?)?\s+in\b"#
    )
    // `for x in`, `for (a, b) in`, `for case let x in`.
    private let loopVariable = compiled(
        #"\bfor\s+(?:case\s+)?(?:let\s+|var\s+)?(?:\(([^()]*)\)|([A-Za-z_][A-Za-z0-9_]*))\s+in\b"#
    )

    /// `pattern`, which is a constant of this file: one that does not compile is a bug the tests catch.
    private static func compiled(_ pattern: String) -> Pattern {
        do { return try Pattern(pattern) } catch { preconditionFailure("LocalBindings pattern \(pattern): \(error)") }
    }

    private func trimmed(_ text: Substring) -> Substring {
        var result = text.drop(while: \.isWhitespace)
        while let last = result.last, last.isWhitespace { result = result.dropLast() }
        return result
    }

    private func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private func isIdentifier(_ text: some StringProtocol) -> Bool {
        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy(isIdentifierCharacter)
    }
}
