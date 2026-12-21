import SwiftHighlight

/// Building blocks for Dikiz's own grammars (written from scratch for this project; patterns
/// follow SwiftHighlight's line-anchored dialect: `\h` is a HEX digit, use `[ \t]` for blanks).
enum GK {
    // MARK: Comments

    static let slashComments: [Rule] = [
        .push(#"/\*"#, "blockComment"),
        .match(#"//.*"#, .commentLine),
    ]
    static let blockCommentStates: [String: GrammarState] = [
        "blockComment": GrammarState(scope: .commentBlock, rules: [.pop(#"\*/"#)]),
    ]
    static let nestedBlockCommentStates: [String: GrammarState] = [
        "blockComment": GrammarState(scope: .commentBlock, rules: [.push(#"/\*"#, "blockComment"), .pop(#"\*/"#)]),
    ]
    /// `#` comment that starts a word.
    static let hashComment: Rule = .match(#"(?<=^|[ \t;(){}\[\],])#.*"#, .commentLine)

    // MARK: Literals

    static let number: Rule = .match(
        #"\b(?:0[xX][\h_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d[\d_]*)?)(?:[A-Za-z_]\w*)?\b"#,
        .number)
    static let leadingDotNumber: Rule = .match(#"(?<![\w.])\.\d[\d_]*(?:[eE][+-]?\d+)?[A-Za-z]*\b"#, .number)

    static let backslash = #"\\(?:x\h{2}|u\h{4}|u\{\h{1,8}\}|.)"#

    static func string(close: String, escape: String? = backslash, singleLine: Bool = true,
                       scope: Scope = .string, extra: [Rule] = []) -> GrammarState {
        var rules = extra
        if let escape { rules.append(.match(escape, .escape)) }
        rules.append(.pop(close))
        return GrammarState(scope: scope, popAtLineEnd: singleLine, rules: rules)
    }

    /// `name` (pushed after `open`) holding code until `close`; nested braces balanced.
    static func interpolation(_ name: String, open: String = #"\{"#, close: String = #"\}"#, include root: String = "root") -> [String: GrammarState] {
        [
            name: [.pop(close, scope: .interpolation), .push(open, name + "Braces"), .include(root)],
            name + "Braces": [.push(open, name + "Braces"), .pop(close), .include(root)],
        ]
    }

    // MARK: Identifiers

    static let functionCall: Rule = .match(#"[A-Za-z_]\w*(?=[ \t]*\()"#, .functionCall)
    static let constantsAndTypes: [Rule] = [
        .match(#"\b[A-Z][A-Z0-9_]*[A-Z0-9]\b(?![ \t]*\()"#, .constantOther),
        .match(#"\b[A-Z]\w*"#, .type),
    ]
    static let property: Rule = .match(#"(?<=\.)[A-Za-z_]\w*"#, .property)

    static func rules(_ lists: [Rule]...) -> [Rule] { lists.flatMap { $0 } }

    static func merge(_ dictionaries: [String: GrammarState]...) -> [String: GrammarState] {
        var result: [String: GrammarState] = [:]
        for d in dictionaries { result.merge(d) { _, new in new } }
        return result
    }

    /// A generic language: comments, strings, keyword classes, numbers, calls, types.
    struct Spec {
        var name: String
        var id: String
        var aliases: [String] = []
        var extensions: [String] = []
        var fileNames: [String] = []
        var firstLine: String? = nil
        var lineComment: [String] = []          // regex prefixes, e.g. ["//"], ["#"], ["--"], [";"]
        var block: (open: String, close: String)? = nil
        var nestedBlock = false
        var doubleQuote = true
        var doubleEscape: String? = GK.backslash // nil: a backslash is a character (`"C:\\"`)
        var doubleSingleLine = false           // the string ends with the line
        var singleEscape: String? = GK.backslash
        var singleQuoteString = false           // '…' is a string (else a char literal if charLiteral)
        var charLiteral = false
        var backtickString = false
        var tripleQuotes = false
        var interpolation: String? = nil       // e.g. #"\$\{"# or #"#\{"# inside double strings
        var control: [String] = []
        var declarations: [String] = []
        var modifiers: [String] = []
        var operators: [String] = []
        var constants: [String] = []
        var types: [String] = []
        var builtins: [String] = []
        var caseInsensitive = false
        var preRules: [Rule] = []               // tried first (after comments)
        var postRules: [Rule] = []              // tried after keywords
        var capitalizedTypes = true
        var extraStates: [String: GrammarState] = [:]
        var identifier: String? = nil
        var wordCharacters: String? = nil
    }

    static func make(_ s: Spec) -> Grammar {
        var root: [Rule] = []
        var states: [String: GrammarState] = [:]
        if let b = s.block {
            root.append(.push(b.open, "blockComment"))
            states["blockComment"] = GrammarState(scope: .commentBlock, rules:
                s.nestedBlock ? [.push(b.open, "blockComment"), .pop(b.close)] : [.pop(b.close)])
        }
        for c in s.lineComment { root.append(.match(c + ".*", .commentLine)) }
        root += s.preRules
        var dq: [Rule] = []
        if let interp = s.interpolation {
            dq.append(.push(interp, "interp", scope: .interpolation))
            // `$(…)` closes with a parenthesis, `${…}` and `#{…}` with a brace.
            let paren = interp.hasSuffix(#"\("#)
            states.merge(interpolation("interp", open: paren ? #"\("# : #"\{"#, close: paren ? #"\)"# : #"\}"#)) { _, n in n }
        }
        if s.tripleQuotes {
            root.append(.push("\"\"\"", "tripleDouble"))
            states["tripleDouble"] = string(close: "\"\"\"", singleLine: false, extra: dq)
            if s.singleQuoteString {
                root.append(.push("'''", "tripleSingle"))
                states["tripleSingle"] = string(close: "'''", singleLine: false)
            }
        }
        if s.doubleQuote {
            root.append(.push("\"", "double"))
            states["double"] = string(close: "\"", escape: s.doubleEscape, singleLine: s.doubleSingleLine, extra: dq)
        }
        if s.singleQuoteString {
            root.append(.push("'", "single"))
            states["single"] = string(close: "'", escape: s.singleEscape, singleLine: true)
        } else if s.charLiteral {
            root.append(.match(#"'(?:\\(?:x\h+|u\h{4}|.)|[^'\\])'"#, .character))
        }
        if s.backtickString {
            root.append(.push("`", "backtick"))
            states["backtick"] = string(close: "`", escape: nil, singleLine: false, extra: dq)
        }
        root.append(number)
        let ci = s.caseInsensitive
        if !s.control.isEmpty { root.append(.words(s.control, .keywordControl, caseInsensitive: ci)) }
        if !s.declarations.isEmpty { root.append(.words(s.declarations, .keywordDeclaration, caseInsensitive: ci)) }
        if !s.modifiers.isEmpty { root.append(.words(s.modifiers, .modifier, caseInsensitive: ci)) }
        if !s.operators.isEmpty { root.append(.words(s.operators, .keywordOperator, caseInsensitive: ci)) }
        if !s.constants.isEmpty { root.append(.words(s.constants, .constant, caseInsensitive: ci)) }
        if !s.types.isEmpty { root.append(.words(s.types, .typeBuiltin, caseInsensitive: ci)) }
        if !s.builtins.isEmpty { root.append(.words(s.builtins, .functionBuiltin, caseInsensitive: ci)) }
        root += s.postRules
        root.append(functionCall)
        if s.capitalizedTypes { root += constantsAndTypes }
        root.append(property)
        states["root"] = GrammarState(rules: root)
        states.merge(s.extraStates) { _, n in n }
        return Grammar(name: s.name, id: s.id, aliases: s.aliases, fileExtensions: s.extensions, fileNames: s.fileNames,
                       firstLinePattern: s.firstLine, identifierPattern: s.identifier, wordCharacters: s.wordCharacters,
                       states: states)
    }
}

/// Custom scopes styled by `CodePalette` (log levels, env masks).
extension Scope {
    static let logError: Scope = "markup.log.error"
    static let logWarning: Scope = "markup.log.warning"
    static let logInfo: Scope = "markup.log.info"
    static let logDebug: Scope = "markup.log.debug"
    static let logTime: Scope = "markup.log.time"
    static let masked: Scope = "markup.masked"
}
