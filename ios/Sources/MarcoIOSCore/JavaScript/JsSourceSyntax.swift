// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A lexical scan of static module declarations, not a rewrite of user code.
/// Literals and comments are consumed before inspecting `import`/`export`,
/// CommonJS `module.exports`/`exports`, DRPY2 `var rule = ...`, CatVod
/// `__jsEvalReturn`, or Python `Spider` declarations.
public struct JsSourceSyntax: Equatable, Hashable, Sendable {
    public let isModule: Bool
    public let hasCommonJsExports: Bool
    public let hasRuleDeclaration: Bool
    public let hasCatSpider: Bool
    public let hasPythonSpider: Bool
    public let references: [String]

    public var hasSpiderExports: Bool {
        isModule || hasCommonJsExports || hasCatSpider
    }

    public var hasDrpyRule: Bool {
        hasRuleDeclaration && !hasSpiderExports
    }

    public static func inspect(_ source: String) -> JsSourceSyntax {
        JsSourceSyntax(source)
    }

    /// Static ES module import/re-export specifiers only.
    public static func esModuleReferences(_ source: String) -> [String] {
        JsSourceSyntax(source).references
    }

    /// Preload bare `require('literal')` calls, including template expressions.
    /// Template text and computed module names are not static dependencies.
    public static func commonJsReferences(_ source: String) -> [String] {
        var scanner = CommonJsReferenceScanner(source)
        return scanner.scan()
    }

    public init(_ source: String) {
        var lexer = JsModuleLexer(source)
        let tokens = lexer.scan()

        var isModule = false
        var hasCommonJsExports = false
        var hasRuleDeclaration = false
        var hasCatSpider = false
        var hasPythonSpider = false
        var references: [String] = []

        let exportNextKeywords: Set<String> = [
            "default", "const", "let", "var", "function", "class", "async", "{", "*",
        ]

        for i in 0..<tokens.count {
            let token = tokens[i]

            // Recognize actual Python Spider declarations after consuming comments/literals,
            // so examples embedded in a JS template cannot select the Python host.
            if token.identifier && (i == 0 || token.newLine) && i + 2 < tokens.count {
                let name = tokens[i + 1]
                let next = tokens[i + 2]
                if token.text == "class"
                    && name.identifier
                    && name.text == "Spider"
                    && (next.text == ":" || next.text == "(")
                {
                    hasPythonSpider = true
                }
                if token.text == "def"
                    && name.identifier
                    && (name.text == "homeContent" || name.text == "searchContent")
                    && next.text == "("
                {
                    hasPythonSpider = true
                }
            }

            if !token.literal && token.identifier {
                let previous = i == 0 ? nil : tokens[i - 1]
                if previous?.text != "." {
                    var member: Int
                    if token.text == "module" {
                        member = Self.propertyEnd(tokens, index: i + 1, name: "exports")
                    } else if token.text == "exports" {
                        member = Self.propertyEnd(tokens, index: i + 1, name: nil)
                    } else {
                        member = -1
                    }
                    if member >= 0 {
                        while member < tokens.count {
                            let next = Self.propertyEnd(tokens, index: member, name: nil)
                            if next < 0 { break }
                            member = next
                        }
                        if member < tokens.count
                            && tokens[member].text == "="
                            && (member + 1 >= tokens.count || tokens[member + 1].text != "=")
                        {
                            hasCommonJsExports = true
                        }
                    }
                }

                if token.topLevel
                    && i + 2 < tokens.count
                    && (token.text == "var" || token.text == "let" || token.text == "const")
                    && tokens[i + 1].identifier
                    && tokens[i + 2].text == "="
                {
                    if tokens[i + 1].text == "rule" {
                        hasRuleDeclaration = true
                    }
                    if tokens[i + 1].text == "__jsEvalReturn" {
                        hasCatSpider = true
                    }
                }

                if token.topLevel
                    && token.text == "function"
                    && i + 2 < tokens.count
                    && tokens[i + 1].identifier
                    && tokens[i + 1].text == "__jsEvalReturn"
                    && tokens[i + 2].text == "("
                {
                    hasCatSpider = true
                }
            }

            if !token.topLevel || token.literal || i + 1 >= tokens.count {
                continue
            }
            let previous = i == 0 ? nil : tokens[i - 1]
            if previous?.text == "." || previous?.text == "?." {
                continue
            }
            if i > 0 && !token.newLine && previous?.text != ";" && previous?.text != "}" {
                continue
            }

            let next = tokens[i + 1]
            if token.text == "import" {
                if next.text == "(" || next.text == "." { continue }
                if next.literal {
                    isModule = true
                    references.append(next.text)
                    continue
                }
                if next.text != "{" && next.text != "*" && !next.identifier {
                    continue
                }
                isModule = true
            } else if token.text == "export" {
                if !exportNextKeywords.contains(next.text) {
                    continue
                }
                isModule = true
                if next.text != "{" && next.text != "*" {
                    continue
                }
            } else {
                continue
            }

            // Import/export clauses can span lines and contain a named binding list.
            var j = i + 1
            while j < tokens.count {
                let part = tokens[j]
                if part.topLevel && part.text == ";" { break }
                if j > i + 1 && part.topLevel && (part.text == "import" || part.text == "export") {
                    break
                }
                if part.topLevel
                    && !part.literal
                    && part.text == "from"
                    && j + 1 < tokens.count
                    && tokens[j + 1].literal
                {
                    references.append(tokens[j + 1].text)
                    break
                }
                j += 1
            }
        }

        self.isModule = isModule
        self.hasCommonJsExports = hasCommonJsExports
        self.hasRuleDeclaration = hasRuleDeclaration
        self.hasCatSpider = hasCatSpider
        self.hasPythonSpider = hasPythonSpider
        self.references = references
    }

    private static func propertyEnd(
        _ tokens: [JsModuleToken],
        index: Int,
        name: String?
    ) -> Int {
        guard index + 1 < tokens.count else { return -1 }
        if tokens[index].text == "."
            && tokens[index + 1].identifier
            && (name == nil || tokens[index + 1].text == name)
        {
            return index + 2
        }
        guard tokens[index].text == "[" else { return -1 }
        if let name = name {
            if index + 2 < tokens.count
                && tokens[index + 1].literal
                && tokens[index + 1].text == name
                && tokens[index + 2].text == "]"
            {
                return index + 3
            }
            return -1
        }
        var depth = 1
        var i = index + 1
        while i < tokens.count {
            if tokens[i].literal {
                i += 1
                continue
            }
            if tokens[i].text == "[" { depth += 1 }
            if tokens[i].text == "]" {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return -1
    }
}

private struct JsModuleToken {
    let text: String
    let topLevel: Bool
    let newLine: Bool
    let literal: Bool
    let identifier: Bool

    init(
        _ text: String,
        topLevel: Bool,
        newLine: Bool,
        literal: Bool = false,
        identifier: Bool = false
    ) {
        self.text = text
        self.topLevel = topLevel
        self.newLine = newLine
        self.literal = literal
        self.identifier = identifier
    }
}

private struct JsModuleLexer {
    private let scalars: [Unicode.Scalar]
    private var at: Int = 0
    private var newLine: Bool = false

    private static let regexAfterTokens: Set<String> = [
        "", "(", "[", "{", ",", ";", ":", "=", "!", "?", "&", "|", "+", "-",
        "*", "%", "^", "~", "<", ">", "return", "throw", "case", "delete",
        "void", "typeof", "yield", "await", "else", "do", "in", "of",
    ]

    init(_ source: String) {
        self.scalars = Array(source.unicodeScalars)
    }

    private func scalar(_ offset: Int = 0) -> Unicode.Scalar? {
        let idx = at + offset
        return (idx >= 0 && idx < scalars.count) ? scalars[idx] : nil
    }

    private func isWord(_ s: Unicode.Scalar?) -> Bool {
        guard let s = s else { return false }
        let v = s.value
        return v >= 0x80
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || (v >= 0x30 && v <= 0x39)
            || v == 0x5F
            || v == 0x24
    }

    private func isWhitespace(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        if v == 0x20 || v == 0x09 || v == 0x0A || v == 0x0D || v == 0x0B || v == 0x0C
            || v == 0xA0 || v == 0xFEFF || v == 0x2028 || v == 0x2029
        {
            return true
        }
        return CharacterSet.whitespacesAndNewlines.contains(s)
    }

    private func isLineTerminator(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        return v == 0x0A || v == 0x0D || v == 0x2028 || v == 0x2029
    }

    private func regexAfter(_ token: String) -> Bool {
        Self.regexAfterTokens.contains(token)
    }

    mutating func scan() -> [JsModuleToken] {
        var tokens: [JsModuleToken] = []
        var braces = 0
        var brackets = 0
        var parentheses = 0
        var previous = ""

        while at < scalars.count {
            if skipTrivia() { continue }
            let top = braces == 0 && brackets == 0 && parentheses == 0
            let line = newLine
            newLine = false
            guard let c = scalar() else { break }

            let token: JsModuleToken
            if c == "\"" || c == "'" {
                token = JsModuleToken(quoted(), topLevel: top, newLine: line, literal: true)
                previous = "<string>"
            } else if c == "`" {
                template()
                token = JsModuleToken("<template>", topLevel: top, newLine: line)
                previous = token.text
            } else if c == "/" && regexAfter(previous) && regex() {
                token = JsModuleToken("<regex>", topLevel: top, newLine: line)
                previous = token.text
            } else if isWord(c) {
                let start = at
                at += 1
                while isWord(scalar()) {
                    at += 1
                }
                let text = String(String.UnicodeScalarView(scalars[start..<at]))
                let firstVal = scalars[start].value
                let startsWithDigit = firstVal >= 0x30 && firstVal <= 0x39
                token = JsModuleToken(text, topLevel: top, newLine: line, identifier: !startsWithDigit)
                previous = text
            } else {
                at += 1
                let ch = String(c)
                if c == "{" { braces += 1 }
                if c == "}" { braces -= 1 }
                if c == "[" { brackets += 1 }
                if c == "]" { brackets -= 1 }
                if c == "(" { parentheses += 1 }
                if c == ")" { parentheses -= 1 }
                token = JsModuleToken(ch, topLevel: top, newLine: line)
                previous = ch
            }
            tokens.append(token)
        }
        return tokens
    }

    private mutating func skipTrivia() -> Bool {
        guard let c = scalar() else { return false }
        if isWhitespace(c) {
            if isLineTerminator(c) { newLine = true }
            at += 1
            return true
        }
        if (c == "/" && scalar(1) == "/") || (at == 0 && c == "#" && scalar(1) == "!") {
            while at < scalars.count, let cur = scalar(), cur != "\n" && cur != "\r" {
                at += 1
            }
            return true
        }
        if c == "/" && scalar(1) == "*" {
            at += 2
            while at < scalars.count && !(scalar() == "*" && scalar(1) == "/") {
                if let cur = scalar(), cur == "\n" || cur == "\r" {
                    newLine = true
                }
                at += 1
            }
            at = min(at + 2, scalars.count)
            return true
        }
        return false
    }

    private mutating func quoted() -> String {
        guard let quote = scalar() else { return "" }
        at += 1
        var out = String.UnicodeScalarView()
        while at < scalars.count {
            let c = scalars[at]
            at += 1
            if c == quote { break }
            if c != "\\" {
                out.append(c)
                continue
            }
            if at >= scalars.count { break }
            let escaped = scalars[at]
            at += 1
            if escaped == "\n" || escaped == "\r" {
                if escaped == "\r" && scalar() == "\n" { at += 1 }
                continue
            }
            if escaped == "x" || escaped == "u" {
                let brace = escaped == "u" && scalar() == "{"
                if brace { at += 1 }
                let end: Int
                if brace {
                    var found = -1
                    var k = at
                    while k < scalars.count {
                        if scalars[k] == "}" {
                            found = k
                            break
                        }
                        k += 1
                    }
                    end = found
                } else {
                    end = at + (escaped == "x" ? 2 : 4)
                }
                if end >= at && end <= scalars.count {
                    let hex = String(String.UnicodeScalarView(scalars[at..<end]))
                    if let cp = UInt32(hex, radix: 16), cp <= 0x10FFFF, let decoded = Unicode.Scalar(cp) {
                        out.append(decoded)
                        at = end + (brace ? 1 : 0)
                        continue
                    }
                }
            }
            switch escaped {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "b": out.append(Unicode.Scalar(0x08)!)
            case "f": out.append(Unicode.Scalar(0x0C)!)
            case "v": out.append(Unicode.Scalar(0x0B)!)
            case "0": out.append(Unicode.Scalar(0x00)!)
            default: out.append(escaped)
            }
        }
        return String(out)
    }

    private mutating func regex() -> Bool {
        var cursor = at + 1
        var inClass = false
        while cursor < scalars.count {
            let c = scalars[cursor]
            cursor += 1
            if c == "\n" || c == "\r" { return false }
            if c == "\\" {
                cursor += 1
                continue
            }
            if c == "[" { inClass = true }
            if c == "]" { inClass = false }
            if c == "/" && !inClass {
                at = cursor
                while isWord(scalar()) {
                    at += 1
                }
                return true
            }
        }
        return false
    }

    private mutating func template() {
        at += 1
        while at < scalars.count {
            let c = scalars[at]
            at += 1
            if c == "\\" {
                if at < scalars.count { at += 1 }
                continue
            }
            if c == "`" { return }
            if c != "$" || scalar() != "{" { continue }
            at += 1
            var depth = 1
            var previous = ""
            while at < scalars.count && depth > 0 {
                if skipTrivia() { continue }
                guard let inner = scalar() else { break }
                if inner == "\"" || inner == "'" {
                    _ = quoted()
                    previous = "<string>"
                } else if inner == "`" {
                    template()
                    previous = "<template>"
                } else if inner == "/" && regexAfter(previous) && regex() {
                    previous = "<regex>"
                } else {
                    at += 1
                    if inner == "{" { depth += 1 }
                    if inner == "}" { depth -= 1 }
                    previous = String(inner)
                }
            }
        }
    }
}

/// Lexical dependency discovery for CommonJS `require('literal')` calls.
/// Keeps a five-token window rather than copying all tokens of a large source.
private struct CommonJsReferenceScanner {
    private struct RecentToken {
        let text: String
        let literal: Bool
    }

    private struct ParenFrame {
        let control: Bool
        let functionValue: Bool?
    }

    private struct ClassFrame {
        let value: Bool
        let parens: Int
        let braces: Int
    }

    private let scalars: [Unicode.Scalar]
    private var references: [String] = []
    private var recent: [RecentToken] = []
    private var at: Int = 0

    private static let expressionKeywords: Set<String> = [
        "return", "throw", "case", "delete", "void", "typeof", "yield",
        "await", "new", "in", "of", "instanceof", "else", "do",
    ]
    private static let statementKeywords: Set<String> = [
        "else", "do", "try", "catch", "finally",
    ]
    private static let controlKeywords: Set<String> = [
        "if", "while", "for", "with", "switch", "catch",
    ]

    init(_ source: String) {
        self.scalars = Array(source.unicodeScalars)
    }

    private func scalar(_ offset: Int = 0) -> Unicode.Scalar? {
        let idx = at + offset
        return (idx >= 0 && idx < scalars.count) ? scalars[idx] : nil
    }

    private func isWord(_ s: Unicode.Scalar?) -> Bool {
        guard let s = s else { return false }
        let v = s.value
        return v >= 0x80
            || (v >= 0x41 && v <= 0x5A)
            || (v >= 0x61 && v <= 0x7A)
            || (v >= 0x30 && v <= 0x39)
            || v == 0x5F
            || v == 0x24
    }

    private func isWhitespace(_ s: Unicode.Scalar) -> Bool {
        let v = s.value
        if v == 0x20 || v == 0x09 || v == 0x0A || v == 0x0D || v == 0x0B || v == 0x0C
            || v == 0xA0 || v == 0xFEFF || v == 0x2028 || v == 0x2029
        {
            return true
        }
        return CharacterSet.whitespacesAndNewlines.contains(s)
    }

    private mutating func emitToken(_ text: String, literal: Bool = false) {
        recent.append(RecentToken(text: text, literal: literal))
        if recent.count > 5 {
            recent.removeFirst()
        }
        guard text == ")" && recent.count >= 4 else { return }
        let start = recent.count - 4
        if recent[start].text == "require"
            && !recent[start].literal
            && recent[start + 1].text == "("
            && recent[start + 2].literal
            && (start == 0 || (recent[start - 1].text != "." && recent[start - 1].text != "?."))
        {
            references.append(recent[start + 2].text)
        }
    }

    mutating func scan() -> [String] {
        scanCode(interpolation: false)
        return references
    }

    private mutating func scanCode(interpolation: Bool) {
        var previous = ""
        var expression = true
        var statement = !interpolation
        var functionValue: Bool? = nil
        var closedFunctionValue: Bool? = nil
        var asyncStatement = false
        var parens: [ParenFrame] = []
        var blockBraces: [Bool] = []
        var classes: [ClassFrame] = []

        while at < scalars.count {
            if skipTrivia() { continue }
            guard let c = scalar() else { break }
            if interpolation && c == "}" && blockBraces.isEmpty {
                at += 1
                return
            }
            if c == "\"" || c == "'" {
                let value = quoted()
                emitToken(value ?? "<invalid-string>", literal: value != nil)
                previous = "<string>"
                expression = false
                statement = false
            } else if c == "`" {
                emitToken("<template>")
                template()
                emitToken("<template>")
                previous = "<template>"
                expression = false
                statement = false
            } else if c == "/" && expression && regex() {
                emitToken("<regex>")
                previous = "<regex>"
                expression = false
                statement = false
            } else if isWord(c) {
                let start = at
                at += 1
                while isWord(scalar()) {
                    at += 1
                }
                let wasStatement = statement
                let before = previous
                previous = String(String.UnicodeScalarView(scalars[start..<at]))
                if previous == "function" {
                    functionValue = !(wasStatement || (before == "async" && asyncStatement))
                }
                if previous == "async" {
                    asyncStatement = wasStatement
                }
                if previous == "class" && before != "." && before != "?." {
                    classes.append(ClassFrame(
                        value: !wasStatement,
                        parens: parens.count,
                        braces: blockBraces.count
                    ))
                }
                emitToken(previous)
                expression = Self.expressionKeywords.contains(previous)
                statement = Self.statementKeywords.contains(previous)
            } else {
                var punct = String(c)
                if let next = scalar(1) {
                    let pair = punct + String(next)
                    if pair == "?." || pair == "=>" || pair == "++" || pair == "--" {
                        punct = pair
                    }
                }
                at += punct.unicodeScalars.count
                if punct == "(" {
                    let isProperty = recent.count >= 2
                        && (recent[recent.count - 2].text == "." || recent[recent.count - 2].text == "?.")
                    parens.append(ParenFrame(
                        control: !isProperty && Self.controlKeywords.contains(previous),
                        functionValue: functionValue
                    ))
                    functionValue = nil
                    expression = true
                    statement = false
                } else if punct == ")" {
                    let header = parens.isEmpty ? nil : parens.removeLast()
                    expression = header?.control ?? false
                    closedFunctionValue = header?.functionValue
                    statement = expression
                } else if punct == "{" {
                    let classBody: ClassFrame?
                    if let last = classes.last, last.parens == parens.count && last.braces == blockBraces.count {
                        classBody = classes.removeLast()
                    } else {
                        classBody = nil
                    }
                    let valueBody = (classBody?.value == true)
                        || previous == "=>"
                        || (previous == ")" && closedFunctionValue == true)
                    blockBraces.append(
                        !valueBody && (classBody != nil || statement || previous == ")" || previous == "=>")
                    )
                    closedFunctionValue = nil
                    expression = true
                    statement = true
                } else if punct == "}" {
                    expression = blockBraces.isEmpty || blockBraces.removeLast()
                    statement = expression
                } else {
                    expression = !(punct == "]" || punct == "." || punct == "?." || punct == "++" || punct == "--")
                    statement = (punct == ";")
                }
                emitToken(punct)
                previous = punct
            }
        }
    }

    private mutating func skipTrivia() -> Bool {
        guard let c = scalar() else { return false }
        if isWhitespace(c) {
            at += 1
            return true
        }
        if (c == "/" && scalar(1) == "/") || (at == 0 && c == "#" && scalar(1) == "!") {
            while at < scalars.count, let cur = scalar(),
                  cur != "\n" && cur != "\r" && cur.value != 0x2028 && cur.value != 0x2029
            {
                at += 1
            }
            return true
        }
        if c == "/" && scalar(1) == "*" {
            at += 2
            while at + 1 < scalars.count && !(scalars[at] == "*" && scalars[at + 1] == "/") {
                at += 1
            }
            at = min(at + 2, scalars.count)
            return true
        }
        return false
    }

    private mutating func quoted() -> String? {
        guard let quote = scalar() else { return nil }
        at += 1
        var out = String.UnicodeScalarView()
        while at < scalars.count {
            let c = scalars[at]
            at += 1
            if c == quote {
                return String(out)
            }
            if c != "\\" {
                out.append(c)
                continue
            }
            if at >= scalars.count { break }
            let escaped = scalars[at]
            at += 1
            if escaped == "\n" || escaped == "\r" {
                if escaped == "\r" && scalar() == "\n" { at += 1 }
                continue
            }
            if escaped == "x" || escaped == "u" {
                let brace = escaped == "u" && scalar() == "{"
                if brace { at += 1 }
                let end: Int
                if brace {
                    var found = -1
                    var k = at
                    while k < scalars.count {
                        if scalars[k] == "}" {
                            found = k
                            break
                        }
                        k += 1
                    }
                    end = found
                } else {
                    end = at + (escaped == "x" ? 2 : 4)
                }
                if end >= at && end <= scalars.count {
                    let hex = String(String.UnicodeScalarView(scalars[at..<end]))
                    if let cp = UInt32(hex, radix: 16), cp <= 0x10FFFF, let decoded = Unicode.Scalar(cp) {
                        out.append(decoded)
                        at = end + (brace ? 1 : 0)
                        continue
                    }
                }
            }
            switch escaped {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "b": out.append(Unicode.Scalar(0x08)!)
            case "f": out.append(Unicode.Scalar(0x0C)!)
            case "v": out.append(Unicode.Scalar(0x0B)!)
            case "0": out.append(Unicode.Scalar(0x00)!)
            default: out.append(escaped)
            }
        }
        return nil
    }

    private mutating func regex() -> Bool {
        var cursor = at + 1
        var inClass = false
        while cursor < scalars.count {
            let c = scalars[cursor]
            cursor += 1
            if c == "\n" || c == "\r" || c.value == 0x2028 || c.value == 0x2029 {
                return false
            }
            if c == "\\" {
                cursor += 1
                continue
            }
            if c == "[" { inClass = true }
            if c == "]" { inClass = false }
            if c == "/" && !inClass {
                at = cursor
                while isWord(scalar()) {
                    at += 1
                }
                return true
            }
        }
        return false
    }

    private mutating func template() {
        at += 1
        while at < scalars.count {
            let c = scalars[at]
            at += 1
            if c == "\\" {
                if at < scalars.count { at += 1 }
            } else if c == "`" {
                return
            } else if c == "$" && scalar() == "{" {
                at += 1
                emitToken("<interpolation>")
                scanCode(interpolation: true)
                emitToken("<interpolation>")
            }
        }
    }
}
