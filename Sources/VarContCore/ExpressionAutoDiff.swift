import Foundation

/// 2nd-order Forward Automatic Differentiation number: (v, d1, d2) = (f(x), f'(x), f''(x)).
public struct Jet2: Sendable, Equatable {
    public var v: Double
    public var d1: Double
    public var d2: Double

    @inlinable
    public init(_ v: Double, _ d1: Double = 0.0, _ d2: Double = 0.0) {
        self.v = v
        self.d1 = d1
        self.d2 = d2
    }

    @inlinable
    public static func variable(_ x: Double) -> Jet2 {
        Jet2(x, 1.0, 0.0)
    }

    @inlinable
    public static func constant(_ c: Double) -> Jet2 {
        Jet2(c, 0.0, 0.0)
    }

    @inlinable
    public var isFinite: Bool {
        v.isFinite && d1.isFinite && d2.isFinite
    }

    @inlinable
    public static prefix func - (u: Jet2) -> Jet2 {
        Jet2(-u.v, -u.d1, -u.d2)
    }

    @inlinable
    public static func + (a: Jet2, b: Jet2) -> Jet2 {
        Jet2(a.v + b.v, a.d1 + b.d1, a.d2 + b.d2)
    }

    @inlinable
    public static func - (a: Jet2, b: Jet2) -> Jet2 {
        Jet2(a.v - b.v, a.d1 - b.d1, a.d2 - b.d2)
    }

    @inlinable
    public static func * (a: Jet2, b: Jet2) -> Jet2 {
        Jet2(
            a.v * b.v,
            a.d1 * b.v + a.v * b.d1,
            a.d2 * b.v + 2.0 * a.d1 * b.d1 + a.v * b.d2
        )
    }

    @inlinable
    public static func / (a: Jet2, b: Jet2) -> Jet2 {
        let inv = 1.0 / b.v
        let q = a.v * inv
        let q1 = (a.d1 - q * b.d1) * inv
        let q2 = (a.d2 - 2.0 * q1 * b.d1 - q * b.d2) * inv
        return Jet2(q, q1, q2)
    }

    /// Chain-rule composition h(u) given f(u.v), f'(u.v), f''(u.v).
    @inlinable
    public static func compose(_ u: Jet2, fv: Double, f1: Double, f2: Double) -> Jet2 {
        let d1 = f1 * u.d1
        let d2 = f2 * u.d1 * u.d1 + f1 * u.d2
        return Jet2(fv, d1, d2)
    }

    /// Exact power u^p for a literal constant exponent p (handles u <= 0 cleanly for integers).
    @inlinable
    public static func powConst(_ u: Jet2, _ p: Double) -> Jet2 {
        guard u.isFinite, p.isFinite else {
            return Jet2(.nan, .nan, .nan)
        }
        if p == 0.0 {
            return Jet2(1.0, 0.0, 0.0)
        }
        if p == 1.0 {
            return u
        }
        if p == 2.0 {
            return Jet2(
                u.v * u.v,
                2.0 * u.v * u.d1,
                2.0 * (u.d1 * u.d1 + u.v * u.d2)
            )
        }
        if p == 3.0 {
            let u2 = u.v * u.v
            return compose(u, fv: u2 * u.v, f1: 3.0 * u2, f2: 6.0 * u.v)
        }
        if p == -1.0 {
            let inv = 1.0 / u.v
            let inv2 = inv * inv
            return compose(u, fv: inv, f1: -inv2, f2: 2.0 * inv2 * inv)
        }
        if p == -2.0 {
            let inv = 1.0 / u.v
            let inv2 = inv * inv
            let inv3 = inv2 * inv
            return compose(u, fv: inv2, f1: -2.0 * inv3, f2: 6.0 * inv2 * inv2)
        }

        // Exact integer exponent check (works for u < 0 and u == 0 when p > 0)
        let rounded = p.rounded()
        if abs(p - rounded) < 1e-13 && abs(rounded) <= 1000.0 {
            let n = Int(rounded)
            if u.v == 0.0 {
                if n > 2 || (n > 0 && u.d1 == 0.0 && u.d2 == 0.0) {
                    return Jet2(0.0, 0.0, 0.0)
                } else {
                    return Jet2(.nan, .nan, .nan)
                }
            }
            let fv = intPow(u.v, n)
            let f1 = p * intPow(u.v, n - 1)
            let f2 = p * (p - 1.0) * intPow(u.v, n - 2)
            return compose(u, fv: fv, f1: f1, f2: f2)
        }

        // Non-integer constant exponent
        if u.v > 0.0 {
            let fv = Foundation.pow(u.v, p)
            let inv = 1.0 / u.v
            let f1 = p * fv * inv
            let f2 = (p - 1.0) * f1 * inv
            return compose(u, fv: fv, f1: f1, f2: f2)
        } else if u.v == 0.0 {
            if p > 2.0 || (p > 0.0 && u.d1 == 0.0 && u.d2 == 0.0) {
                return Jet2(0.0, 0.0, 0.0)
            } else {
                return Jet2(.nan, .nan, .nan)
            }
        } else {
            return Jet2(.nan, .nan, .nan)
        }
    }

    @inlinable
    internal static func intPow(_ x: Double, _ n: Int) -> Double {
        if n == 0 { return 1.0 }
        var base = n > 0 ? x : 1.0 / x
        var exp = abs(n)
        var res = 1.0
        while exp > 0 {
            if (exp & 1) == 1 { res *= base }
            base *= base
            exp >>= 1
        }
        return res
    }

    /// General power u^w = exp(w * log(u)) for variable exponent w (requires u > 0).
    @inlinable
    public static func pow(_ u: Jet2, _ w: Jet2) -> Jet2 {
        if w.d1 == 0.0 && w.d2 == 0.0 {
            return powConst(u, w.v)
        }
        guard u.v > 0.0 else {
            return Jet2(.nan, .nan, .nan)
        }
        return exp(w * log(u))
    }

    @inlinable
    public static func exp(_ u: Jet2) -> Jet2 {
        let e = Foundation.exp(u.v)
        return compose(u, fv: e, f1: e, f2: e)
    }

    @inlinable
    public static func log(_ u: Jet2) -> Jet2 {
        guard u.v > 0.0 else { return Jet2(.nan, .nan, .nan) }
        let inv = 1.0 / u.v
        return compose(u, fv: Foundation.log(u.v), f1: inv, f2: -inv * inv)
    }

    @inlinable
    public static func sqrt(_ u: Jet2) -> Jet2 {
        guard u.v > 0.0 else { return Jet2(.nan, .nan, .nan) }
        let s = Foundation.sqrt(u.v)
        let f1 = 0.5 / s
        let f2 = -0.25 / (s * u.v)
        return compose(u, fv: s, f1: f1, f2: f2)
    }

    @inlinable
    public static func sin(_ u: Jet2) -> Jet2 {
        let s = Foundation.sin(u.v)
        let c = Foundation.cos(u.v)
        return compose(u, fv: s, f1: c, f2: -s)
    }

    @inlinable
    public static func cos(_ u: Jet2) -> Jet2 {
        let s = Foundation.sin(u.v)
        let c = Foundation.cos(u.v)
        return compose(u, fv: c, f1: -s, f2: -c)
    }

    @inlinable
    public static func tan(_ u: Jet2) -> Jet2 {
        let t = Foundation.tan(u.v)
        let sec2 = 1.0 + t * t
        return compose(u, fv: t, f1: sec2, f2: 2.0 * t * sec2)
    }

    @inlinable
    public static func sinh(_ u: Jet2) -> Jet2 {
        let sh = Foundation.sinh(u.v)
        let ch = Foundation.cosh(u.v)
        return compose(u, fv: sh, f1: ch, f2: sh)
    }

    @inlinable
    public static func cosh(_ u: Jet2) -> Jet2 {
        let sh = Foundation.sinh(u.v)
        let ch = Foundation.cosh(u.v)
        return compose(u, fv: ch, f1: sh, f2: ch)
    }

    @inlinable
    public static func tanh(_ u: Jet2) -> Jet2 {
        let th = Foundation.tanh(u.v)
        let sech2 = 1.0 - th * th
        return compose(u, fv: th, f1: sech2, f2: -2.0 * th * sech2)
    }

    @inlinable
    public static func atan(_ u: Jet2) -> Jet2 {
        let d = 1.0 + u.v * u.v
        let inv = 1.0 / d
        return compose(u, fv: Foundation.atan(u.v), f1: inv, f2: -2.0 * u.v * inv * inv)
    }

    @inlinable
    public static func absSmooth(_ u: Jet2) -> Jet2 {
        guard u.v.isFinite, !u.d1.isNaN, !u.d2.isNaN else {
            return Jet2(.nan, .nan, .nan)
        }
        if u.v > 0.0 { return u }
        if u.v < 0.0 { return -u }
        if u.d1 != 0.0 { return Jet2(0.0, .nan, .nan) }
        if u.d2 > 0.0 { return Jet2(0.0, 0.0, u.d2) }
        if u.d2 < 0.0 { return Jet2(0.0, 0.0, -u.d2) }
        return Jet2(0.0, 0.0, 0.0)
    }
}

/// Errors emitted while lexing, parsing, or compiling a mathematical expression.
public struct ExpressionError: Error, LocalizedError, Sendable, Equatable {
    public let message: String
    public let position: Int?

    public init(_ message: String, position: Int? = nil) {
        self.message = message
        self.position = position
    }

    public var errorDescription: String? {
        if let position {
            return "\(message) (at character \(position + 1))"
        }
        return message
    }
}

/// Compiled bytecode instruction for fast zero-allocation Jet2 evaluation.
internal enum ExprOp: Sendable, Equatable {
    case pushConst(Double)
    case pushVar
    case add
    case sub
    case mul
    case div
    case neg
    case powConst(Double)
    case powVar
    case fnExp
    case fnLog
    case fnSqrt
    case fnSin
    case fnCos
    case fnTan
    case fnSinh
    case fnCosh
    case fnTanh
    case fnAtan
    case fnAbs
}

/// A compiled scalar mathematical expression W(x) with exact 0th, 1st, and 2nd derivatives via Jet2.
///
/// Supported syntax:
/// - Operators: `+`, `-`, `*`, `/`, `^` (right-associative; unary minus has lower precedence than `^`,
///   so `-x^2` parses as `-(x^2)` and `x^-2` parses as `x^(-2)`).
/// - Implicit multiplication: `2x`, `2(x+1)`, `(x-1)(x+1)`, `2sin(x)`.
/// - Functions: `exp`, `log` / `ln`, `sqrt`, `sin`, `cos`, `tan`, `sinh`, `cosh`, `tanh`, `atan`, `abs`.
/// - Constant: `pi`. Note: `e` is intentionally NOT bound to Euler's constant so users can write
///   Lagrangian potentials like `e^2 / (2 + e^2)` naturally! Use `exp(...)` for exponentials.
public struct CompiledExpression: Sendable, Equatable {
    public let source: String
    public let variableNames: [String]
    public let parameters: [String: Double]
    public let warnings: [String]
    internal let ops: [ExprOp]
    internal let maxStackDepth: Int

    public static let builtinFunctions: Set<String> = [
        "exp", "log", "ln", "sqrt", "sin", "cos", "tan", "sinh", "cosh", "tanh", "atan", "abs"
    ]

    public init(
        source: String,
        variableNames: [String] = ["e", "eps", "x", "eta", "u"],
        parameters: [String: Double] = [:]
    ) throws {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ExpressionError("Expression is empty.")
        }
        for name in parameters.keys {
            if Self.builtinFunctions.contains(name) || name == "pi" {
                throw ExpressionError("Parameter '\(name)' collides with a built-in symbol.")
            }
            if variableNames.contains(name) {
                throw ExpressionError("Parameter '\(name)' collides with the active variable name.")
            }
        }

        let (tokens, lexWarnings) = try Self.tokenize(trimmed, variableNames: Set(variableNames))
        var parser = Parser(tokens: tokens, variableNames: Set(variableNames), parameters: parameters)
        let rootIdx = try parser.parseExpression()
        if !parser.isAtEnd {
            let tok = parser.current
            throw ExpressionError("Unexpected token '\(tok.text)'.", position: tok.pos)
        }

        var ops: [ExprOp] = []
        Self.emitIterative(root: rootIdx, nodes: parser.nodes, into: &ops)

        var depth = 0
        var maxDepth = 1
        for op in ops {
            switch op {
            case .pushConst, .pushVar:
                depth += 1
                if depth > maxDepth { maxDepth = depth }
            case .add, .sub, .mul, .div, .powVar:
                depth -= 1
            case .neg, .powConst, .fnExp, .fnLog, .fnSqrt, .fnSin, .fnCos, .fnTan, .fnSinh, .fnCosh, .fnTanh, .fnAtan, .fnAbs:
                break
            }
        }

        self.source = trimmed
        self.variableNames = variableNames
        self.parameters = parameters
        self.warnings = lexWarnings
        self.ops = ops
        self.maxStackDepth = max(1, maxDepth)
    }

    /// Evaluate W(x), W'(x), W''(x) using a caller-provided scratch stack (zero heap allocation).
    public func evaluateJet(_ x: Double, stack: inout [Jet2]) -> Jet2 {
        if stack.count < maxStackDepth {
            stack = Array(repeating: Jet2(0), count: maxStackDepth)
        }
        var sp = 0
        for op in ops {
            switch op {
            case .pushConst(let c):
                stack[sp] = Jet2.constant(c)
                sp += 1
            case .pushVar:
                stack[sp] = Jet2.variable(x)
                sp += 1
            case .add:
                sp -= 1
                stack[sp - 1] = stack[sp - 1] + stack[sp]
            case .sub:
                sp -= 1
                stack[sp - 1] = stack[sp - 1] - stack[sp]
            case .mul:
                sp -= 1
                stack[sp - 1] = stack[sp - 1] * stack[sp]
            case .div:
                sp -= 1
                stack[sp - 1] = stack[sp - 1] / stack[sp]
            case .neg:
                stack[sp - 1] = -stack[sp - 1]
            case .powConst(let p):
                stack[sp - 1] = Jet2.powConst(stack[sp - 1], p)
            case .powVar:
                sp -= 1
                stack[sp - 1] = Jet2.pow(stack[sp - 1], stack[sp])
            case .fnExp:
                stack[sp - 1] = Jet2.exp(stack[sp - 1])
            case .fnLog:
                stack[sp - 1] = Jet2.log(stack[sp - 1])
            case .fnSqrt:
                stack[sp - 1] = Jet2.sqrt(stack[sp - 1])
            case .fnSin:
                stack[sp - 1] = Jet2.sin(stack[sp - 1])
            case .fnCos:
                stack[sp - 1] = Jet2.cos(stack[sp - 1])
            case .fnTan:
                stack[sp - 1] = Jet2.tan(stack[sp - 1])
            case .fnSinh:
                stack[sp - 1] = Jet2.sinh(stack[sp - 1])
            case .fnCosh:
                stack[sp - 1] = Jet2.cosh(stack[sp - 1])
            case .fnTanh:
                stack[sp - 1] = Jet2.tanh(stack[sp - 1])
            case .fnAtan:
                stack[sp - 1] = Jet2.atan(stack[sp - 1])
            case .fnAbs:
                stack[sp - 1] = Jet2.absSmooth(stack[sp - 1])
            }
        }
        return stack[0]
    }

    /// Convenience scalar evaluation allocating a tiny local stack.
    public func evaluate(_ x: Double) -> Jet2 {
        var stack = Array(repeating: Jet2(0), count: maxStackDepth)
        return evaluateJet(x, stack: &stack)
    }

    // MARK: - Lexer & Recursive-Descent Parser

    private enum TokenKind: Equatable {
        case number(Double)
        case ident(String)
        case plus, minus, star, slash, caret
        case lparen, rparen
        case eof
    }

    private struct Token {
        let kind: TokenKind
        let text: String
        let pos: Int
    }

    private static func tokenize(_ src: String, variableNames: Set<String>) throws -> ([Token], [String]) {
        let chars = Array(src)
        let n = chars.count
        var i = 0
        var raw: [Token] = []
        var warnings: [String] = []
        let hasLowercaseEVar = variableNames.contains("e")

        while i < n {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
                continue
            }
            let start = i
            if c.isNumber || (c == "." && i + 1 < n && chars[i + 1].isNumber) {
                var sawDot = (c == ".")
                i += 1
                while i < n && (chars[i].isNumber || (!sawDot && chars[i] == ".")) {
                    if chars[i] == "." { sawDot = true }
                    i += 1
                }
                // Scientific notation e.g. 1e-3, 2.5E+4 (only if followed by digits or +/-digits)
                var usedLowercaseESci = false
                if i < n && (chars[i] == "e" || chars[i] == "E") {
                    let isLowerE = (chars[i] == "e")
                    var j = i + 1
                    if j < n && (chars[j] == "+" || chars[j] == "-") { j += 1 }
                    if j < n && chars[j].isNumber {
                        i = j
                        while i < n && chars[i].isNumber { i += 1 }
                        usedLowercaseESci = isLowerE
                    }
                }
                let text = String(chars[start..<i])
                guard let val = Double(text) else {
                    throw ExpressionError("Invalid numeric literal '\(text)'.", position: start)
                }
                if usedLowercaseESci && hasLowercaseEVar {
                    warnings.append("'\(text)' parsed as scientific notation (\(val)); write explicit '*' if you meant variable 'e'.")
                }
                raw.append(Token(kind: .number(val), text: text, pos: start))
                continue
            }
            if c.isLetter || c == "_" {
                i += 1
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
                    i += 1
                }
                let text = String(chars[start..<i])
                raw.append(Token(kind: .ident(text), text: text, pos: start))
                continue
            }
            switch c {
            case "+": raw.append(Token(kind: .plus, text: "+", pos: start))
            case "-": raw.append(Token(kind: .minus, text: "-", pos: start))
            case "*":
                if i + 1 < n && chars[i + 1] == "*" {
                    raw.append(Token(kind: .caret, text: "**", pos: start))
                    i += 1
                } else {
                    raw.append(Token(kind: .star, text: "*", pos: start))
                }
            case "/": raw.append(Token(kind: .slash, text: "/", pos: start))
            case "^": raw.append(Token(kind: .caret, text: "^", pos: start))
            case "(": raw.append(Token(kind: .lparen, text: "(", pos: start))
            case ")": raw.append(Token(kind: .rparen, text: ")", pos: start))
            default:
                throw ExpressionError("Unexpected character '\(c)'.", position: start)
            }
            i += 1
        }

        // Insert implicit '*' between adjacent value-ending and value-starting tokens:
        // e.g. `2x`, `2(x+1)`, `(x-1)(x+1)`, `2sin(x)`, `)x`.
        var out: [Token] = []
        out.reserveCapacity(raw.count + 8)
        for idx in 0..<raw.count {
            let cur = raw[idx]
            if let prev = out.last {
                let prevEndsValue: Bool = {
                    switch prev.kind {
                    case .number, .rparen: return true
                    case .ident(let name): return !builtinFunctions.contains(name)
                    default: return false
                    }
                }()
                let curStartsValue: Bool = {
                    switch cur.kind {
                    case .ident, .lparen: return true
                    default: return false
                    }
                }()
                if prevEndsValue && curStartsValue {
                    out.append(Token(kind: .star, text: "*", pos: cur.pos))
                }
            }
            out.append(cur)
        }
        out.append(Token(kind: .eof, text: "", pos: n))
        return (out, warnings)
    }

    /// Arena-backed AST node (zero recursive deinit; safe for arbitrarily wide expressions).
    private enum ASTNode {
        case constant(Double)
        case variable
        case unaryNeg(Int)
        case binary(BinOp, Int, Int)
        case call(String, Int)

        enum BinOp { case add, sub, mul, div, pow }
    }

    private struct Parser {
        static let maxRecursionDepth = 256

        let tokens: [Token]
        let variableNames: Set<String>
        let parameters: [String: Double]
        var index: Int = 0
        var depth: Int = 0
        var nodes: [ASTNode] = []

        var current: Token { tokens[index] }
        var isAtEnd: Bool { current.kind == .eof }

        mutating func advance() -> Token {
            let t = tokens[index]
            if index + 1 < tokens.count { index += 1 }
            return t
        }

        mutating func push(_ node: ASTNode) -> Int {
            let idx = nodes.count
            nodes.append(node)
            return idx
        }

        func constantValue(_ idx: Int) -> Double? {
            if case .constant(let v) = nodes[idx] { return v }
            return nil
        }

        mutating func makeNeg(_ a: Int) -> Int {
            if let c = constantValue(a) {
                return push(.constant(-c))
            }
            return push(.unaryNeg(a))
        }

        mutating func makeBinary(_ op: ASTNode.BinOp, _ lhs: Int, _ rhs: Int) -> Int {
            if let cl = constantValue(lhs), let cr = constantValue(rhs) {
                switch op {
                case .add: return push(.constant(cl + cr))
                case .sub: return push(.constant(cl - cr))
                case .mul: return push(.constant(cl * cr))
                case .div where cr != 0.0: return push(.constant(cl / cr))
                case .pow:
                    let folded = Jet2.powConst(Jet2.constant(cl), cr)
                    if folded.v.isFinite {
                        return push(.constant(folded.v))
                    }
                default: break
                }
            }
            return push(.binary(op, lhs, rhs))
        }

        mutating func enterDepth(pos: Int) throws {
            depth += 1
            if depth > Self.maxRecursionDepth {
                throw ExpressionError("Expression nesting depth exceeds limit (\(Self.maxRecursionDepth)).", position: pos)
            }
        }

        mutating func leaveDepth() {
            depth -= 1
        }

        // expr -> term (('+' | '-') term)*
        mutating func parseExpression() throws -> Int {
            try enterDepth(pos: current.pos)
            defer { leaveDepth() }
            var lhs = try parseTerm()
            while true {
                switch current.kind {
                case .plus:
                    _ = advance()
                    lhs = makeBinary(.add, lhs, try parseTerm())
                case .minus:
                    _ = advance()
                    lhs = makeBinary(.sub, lhs, try parseTerm())
                default:
                    return lhs
                }
            }
        }

        // term -> unary (('*' | '/') unary)*
        mutating func parseTerm() throws -> Int {
            var lhs = try parseUnary()
            while true {
                switch current.kind {
                case .star:
                    _ = advance()
                    lhs = makeBinary(.mul, lhs, try parseUnary())
                case .slash:
                    _ = advance()
                    lhs = makeBinary(.div, lhs, try parseUnary())
                default:
                    return lhs
                }
            }
        }

        // unary -> ('+' | '-')* power  (iterative over leading unary signs to prevent stack overflow)
        mutating func parseUnary() throws -> Int {
            var negate = false
            while true {
                switch current.kind {
                case .plus:
                    _ = advance()
                case .minus:
                    _ = advance()
                    negate.toggle()
                default:
                    let inner = try parsePower()
                    return negate ? makeNeg(inner) : inner
                }
            }
        }

        // power -> primary ('^' unary)?  (right-associative, allows negative exponent `x^-2`)
        mutating func parsePower() throws -> Int {
            let base = try parsePrimary()
            if current.kind == .caret {
                let pos = current.pos
                _ = advance()
                try enterDepth(pos: pos)
                defer { leaveDepth() }
                let exp = try parseUnary()
                return makeBinary(.pow, base, exp)
            }
            return base
        }

        mutating func parsePrimary() throws -> Int {
            let tok = current
            switch tok.kind {
            case .number(let v):
                _ = advance()
                return push(.constant(v))
            case .ident(let name):
                _ = advance()
                if CompiledExpression.builtinFunctions.contains(name) {
                    guard current.kind == .lparen else {
                        throw ExpressionError("Expected '(' after function '\(name)'.", position: current.pos)
                    }
                    _ = advance()
                    let arg = try parseExpression()
                    guard current.kind == .rparen else {
                        throw ExpressionError("Expected ')' closing '\(name)(...)'.", position: current.pos)
                    }
                    _ = advance()
                    return push(.call(name, arg))
                }
                if name == "pi" {
                    return push(.constant(Double.pi))
                }
                if variableNames.contains(name) {
                    return push(.variable)
                }
                if let pVal = parameters[name] {
                    return push(.constant(pVal))
                }
                throw ExpressionError("Unknown identifier '\(name)'. Define it as a parameter or use variable \(variableNames.sorted().joined(separator: "/")).", position: tok.pos)
            case .lparen:
                _ = advance()
                let inner = try parseExpression()
                guard current.kind == .rparen else {
                    throw ExpressionError("Unmatched '(' — expected ')'.", position: current.pos)
                }
                _ = advance()
                return inner
            default:
                throw ExpressionError("Expected expression before '\(tok.text.isEmpty ? "end of input" : tok.text)'.", position: tok.pos)
            }
        }
    }

    /// Iterative post-order bytecode emitter over the arena AST (zero recursion).
    private static func emitIterative(root: Int, nodes: [ASTNode], into ops: inout [ExprOp]) {
        enum WorkItem {
            case visit(Int)
            case emitOp(ExprOp)
        }
        var stack: [WorkItem] = [.visit(root)]
        stack.reserveCapacity(64)

        while let item = stack.popLast() {
            switch item {
            case .emitOp(let op):
                ops.append(op)
            case .visit(let idx):
                switch nodes[idx] {
                case .constant(let c):
                    ops.append(.pushConst(c))
                case .variable:
                    ops.append(.pushVar)
                case .unaryNeg(let a):
                    stack.append(.emitOp(.neg))
                    stack.append(.visit(a))
                case .binary(let op, let lhs, let rhs):
                    if op == .pow, case .constant(let p) = nodes[rhs] {
                        stack.append(.emitOp(.powConst(p)))
                        stack.append(.visit(lhs))
                    } else {
                        let byteOp: ExprOp = switch op {
                        case .add: .add
                        case .sub: .sub
                        case .mul: .mul
                        case .div: .div
                        case .pow: .powVar
                        }
                        stack.append(.emitOp(byteOp))
                        stack.append(.visit(rhs))
                        stack.append(.visit(lhs))
                    }
                case .call(let name, let arg):
                    let fnOp: ExprOp? = switch name {
                    case "exp": .fnExp
                    case "log", "ln": .fnLog
                    case "sqrt": .fnSqrt
                    case "sin": .fnSin
                    case "cos": .fnCos
                    case "tan": .fnTan
                    case "sinh": .fnSinh
                    case "cosh": .fnCosh
                    case "tanh": .fnTanh
                    case "atan": .fnAtan
                    case "abs": .fnAbs
                    default: nil
                    }
                    if let fnOp {
                        stack.append(.emitOp(fnOp))
                    }
                    stack.append(.visit(arg))
                }
            }
        }
    }
}
