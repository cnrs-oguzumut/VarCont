import Foundation

/// Stack-allocated 2D second-order dual number (truncated 2D Taylor jet):
/// stores `(v, dx, dy, dxx, dxy, dyy)` for exact value, gradient `(f_x, f_y)`,
/// and symmetric 2x2 Hessian `(f_xx, f_xy, f_yy)` with zero heap allocations.
public struct Jet2D: Sendable, Equatable {
    public var v: Double
    public var dx: Double
    public var dy: Double
    public var dxx: Double
    public var dxy: Double
    public var dyy: Double

    @inlinable
    public init(
        _ v: Double,
        dx: Double = 0.0,
        dy: Double = 0.0,
        dxx: Double = 0.0,
        dxy: Double = 0.0,
        dyy: Double = 0.0
    ) {
        self.v = v
        self.dx = dx
        self.dy = dy
        self.dxx = dxx
        self.dxy = dxy
        self.dyy = dyy
    }

    public static let nan = Jet2D(.nan, dx: .nan, dy: .nan, dxx: .nan, dxy: .nan, dyy: .nan)

    @inlinable
    public var isFinite: Bool {
        v.isFinite && dx.isFinite && dy.isFinite && dxx.isFinite && dxy.isFinite && dyy.isFinite
    }

    /// Closed-form smallest eigenvalue of the 2x2 symmetric Hessian `[[dxx, dxy], [dxy, dyy]]`.
    /// Strictly negative inside the 2D spinodal / loss-of-ellipticity region.
    @inlinable
    public var minHessianEigenvalue: Double {
        guard dxx.isFinite && dxy.isFinite && dyy.isFinite else { return .nan }
        let tr = dxx + dyy
        let diff = dxx - dyy
        let disc = Foundation.sqrt(max(0.0, diff * diff + 4.0 * dxy * dxy))
        return 0.5 * (tr - disc)
    }

    /// Univariate chain rule `phi(u)` given `(phi, phi', phi'')` at `u.v`.
    @inlinable
    public func compose(val: Double, d1: Double, d2: Double) -> Jet2D {
        guard isFinite && val.isFinite && d1.isFinite && d2.isFinite else { return .nan }
        return Jet2D(
            val,
            dx: d1 * dx,
            dy: d1 * dy,
            dxx: d2 * dx * dx + d1 * dxx,
            dxy: d2 * dx * dy + d1 * dxy,
            dyy: d2 * dy * dy + d1 * dyy
        )
    }

    @inlinable
    public static prefix func - (a: Jet2D) -> Jet2D {
        guard a.isFinite else { return .nan }
        return Jet2D(-a.v, dx: -a.dx, dy: -a.dy, dxx: -a.dxx, dxy: -a.dxy, dyy: -a.dyy)
    }

    @inlinable
    public static func + (a: Jet2D, b: Jet2D) -> Jet2D {
        guard a.isFinite && b.isFinite else { return .nan }
        return Jet2D(
            a.v + b.v,
            dx: a.dx + b.dx,
            dy: a.dy + b.dy,
            dxx: a.dxx + b.dxx,
            dxy: a.dxy + b.dxy,
            dyy: a.dyy + b.dyy
        )
    }

    @inlinable
    public static func - (a: Jet2D, b: Jet2D) -> Jet2D {
        guard a.isFinite && b.isFinite else { return .nan }
        return Jet2D(
            a.v - b.v,
            dx: a.dx - b.dx,
            dy: a.dy - b.dy,
            dxx: a.dxx - b.dxx,
            dxy: a.dxy - b.dxy,
            dyy: a.dyy - b.dyy
        )
    }

    @inlinable
    public static func * (a: Jet2D, b: Jet2D) -> Jet2D {
        guard a.isFinite && b.isFinite else { return .nan }
        return Jet2D(
            a.v * b.v,
            dx: a.dx * b.v + a.v * b.dx,
            dy: a.dy * b.v + a.v * b.dy,
            dxx: a.dxx * b.v + 2.0 * a.dx * b.dx + a.v * b.dxx,
            dxy: a.dxy * b.v + a.dx * b.dy + a.dy * b.dx + a.v * b.dxy,
            dyy: a.dyy * b.v + 2.0 * a.dy * b.dy + a.v * b.dyy
        )
    }

    @inlinable
    public static func / (a: Jet2D, b: Jet2D) -> Jet2D {
        guard a.isFinite && b.isFinite && b.v != 0.0 else { return .nan }
        let inv1 = 1.0 / b.v
        let inv2 = inv1 * inv1
        let inv3 = inv2 * inv1
        let invB = b.compose(val: inv1, d1: -inv2, d2: 2.0 * inv3)
        return a * invB
    }

    @inlinable
    public func powConst(_ p: Double) -> Jet2D {
        guard isFinite && p.isFinite else { return .nan }
        if p == 0.0 { return Jet2D(1.0) }
        if p == 1.0 { return self }
        if p == 2.0 { return self * self }
        if p == 3.0 {
            return compose(val: v * v * v, d1: 3.0 * v * v, d2: 6.0 * v)
        }
        if p == 4.0 {
            let v2 = v * v
            return compose(val: v2 * v2, d1: 4.0 * v2 * v, d2: 12.0 * v2)
        }
        if v == 0.0 {
            if p > 2.0 { return Jet2D(0.0) }
            return .nan
        }
        if v < 0.0 && p != floor(p) {
            return .nan
        }
        let vp = Foundation.pow(v, p)
        let d1 = p * Foundation.pow(v, p - 1.0)
        let d2 = p * (p - 1.0) * Foundation.pow(v, p - 2.0)
        return compose(val: vp, d1: d1, d2: d2)
    }

    @inlinable
    public static func pow(_ a: Jet2D, _ b: Jet2D) -> Jet2D {
        guard a.isFinite && b.isFinite else { return .nan }
        if b.dx == 0.0 && b.dy == 0.0 && b.dxx == 0.0 && b.dxy == 0.0 && b.dyy == 0.0 {
            return a.powConst(b.v)
        }
        guard a.v > 0.0 else { return .nan }
        return Jet2D.exp(b * Jet2D.log(a))
    }

    @inlinable
    public static func sin(_ a: Jet2D) -> Jet2D {
        let s = Foundation.sin(a.v)
        let c = Foundation.cos(a.v)
        return a.compose(val: s, d1: c, d2: -s)
    }

    @inlinable
    public static func cos(_ a: Jet2D) -> Jet2D {
        let s = Foundation.sin(a.v)
        let c = Foundation.cos(a.v)
        return a.compose(val: c, d1: -s, d2: -c)
    }

    @inlinable
    public static func tan(_ a: Jet2D) -> Jet2D {
        let t = Foundation.tan(a.v)
        let c = Foundation.cos(a.v)
        guard Swift.abs(c) > 1e-14 else { return .nan }
        let sec2 = 1.0 / (c * c)
        return a.compose(val: t, d1: sec2, d2: 2.0 * sec2 * t)
    }

    @inlinable
    public static func exp(_ a: Jet2D) -> Jet2D {
        let e = Foundation.exp(a.v)
        return a.compose(val: e, d1: e, d2: e)
    }

    @inlinable
    public static func log(_ a: Jet2D) -> Jet2D {
        guard a.v > 0.0 else { return .nan }
        let inv = 1.0 / a.v
        return a.compose(val: Foundation.log(a.v), d1: inv, d2: -inv * inv)
    }

    @inlinable
    public static func sqrt(_ a: Jet2D) -> Jet2D {
        guard a.v > 0.0 else { return .nan }
        let r = Foundation.sqrt(a.v)
        return a.compose(val: r, d1: 0.5 / r, d2: -0.25 / (a.v * r))
    }

    @inlinable
    public static func sinh(_ a: Jet2D) -> Jet2D {
        let sh = Foundation.sinh(a.v)
        let ch = Foundation.cosh(a.v)
        return a.compose(val: sh, d1: ch, d2: sh)
    }

    @inlinable
    public static func cosh(_ a: Jet2D) -> Jet2D {
        let sh = Foundation.sinh(a.v)
        let ch = Foundation.cosh(a.v)
        return a.compose(val: ch, d1: sh, d2: ch)
    }

    @inlinable
    public static func tanh(_ a: Jet2D) -> Jet2D {
        let th = Foundation.tanh(a.v)
        let sech2 = 1.0 - th * th
        return a.compose(val: th, d1: sech2, d2: -2.0 * th * sech2)
    }

    @inlinable
    public static func abs(_ a: Jet2D) -> Jet2D {
        guard a.isFinite else { return .nan }
        if a.v > 0.0 { return a }
        if a.v < 0.0 { return -a }
        return Jet2D(0.0)
    }
}

/// Compiled bytecode 2D potential expression `f(gx, gy)` supporting `gx`, `gy`,
/// automatic isotropic invariant alias `s = gx^2 + gy^2`, and arbitrary named parameters.
public struct CompiledExpression2D: Sendable {
    public enum Op: Sendable, Equatable {
        case pushConst(Double)
        case pushGx
        case pushGy
        case pushS // gx^2 + gy^2 (C^\infty smooth at origin)
        case negate
        case add, sub, mul, div, pow
        case fnSin, fnCos, fnTan, fnExp, fnLog, fnSqrt, fnSinh, fnCosh, fnTanh, fnAbs
    }

    public let source: String
    public let ops: [Op]
    public let maxStackDepth: Int
    public let warnings: [String]

    public init(source: String, parameters: [String: Double] = [:]) throws {
        self.source = source
        let tokens = try Self.tokenize(source)
        var parser = Parser(tokens: tokens, parameters: parameters)
        let root = try parser.parseExpression()
        guard parser.peek() == .eof else {
            throw ExpressionError("Unexpected token '\(parser.peek())' after expression")
        }
        var opsOut: [Op] = []
        var stackCur = 0
        var stackMax = 0
        Self.emitIterative(root: root, nodes: parser.nodes, into: &opsOut, stackCur: &stackCur, stackMax: &stackMax)
        self.ops = opsOut
        self.maxStackDepth = max(1, stackMax)
        self.warnings = parser.warnings
    }

    /// Evaluate exact `(v, dx, dy, dxx, dxy, dyy)` using a caller-owned scratch stack (zero heap allocations).
    @inlinable
    public func evaluate(_ gx: Double, _ gy: Double, stack: inout [Jet2D]) -> Jet2D {
        guard gx.isFinite && gy.isFinite else { return .nan }
        if stack.count < maxStackDepth {
            stack = Array(repeating: Jet2D(0.0), count: maxStackDepth)
        }
        var sp = 0
        for op in ops {
            switch op {
            case .pushConst(let c):
                stack[sp] = Jet2D(c); sp += 1
            case .pushGx:
                stack[sp] = Jet2D(gx, dx: 1.0); sp += 1
            case .pushGy:
                stack[sp] = Jet2D(gy, dy: 1.0); sp += 1
            case .pushS:
                stack[sp] = Jet2D(gx * gx + gy * gy, dx: 2.0 * gx, dy: 2.0 * gy, dxx: 2.0, dxy: 0.0, dyy: 2.0); sp += 1
            case .negate:
                stack[sp - 1] = -stack[sp - 1]
            case .add:
                sp -= 1; stack[sp - 1] = stack[sp - 1] + stack[sp]
            case .sub:
                sp -= 1; stack[sp - 1] = stack[sp - 1] - stack[sp]
            case .mul:
                sp -= 1; stack[sp - 1] = stack[sp - 1] * stack[sp]
            case .div:
                sp -= 1; stack[sp - 1] = stack[sp - 1] / stack[sp]
            case .pow:
                sp -= 1; stack[sp - 1] = Jet2D.pow(stack[sp - 1], stack[sp])
            case .fnSin:
                stack[sp - 1] = Jet2D.sin(stack[sp - 1])
            case .fnCos:
                stack[sp - 1] = Jet2D.cos(stack[sp - 1])
            case .fnTan:
                stack[sp - 1] = Jet2D.tan(stack[sp - 1])
            case .fnExp:
                stack[sp - 1] = Jet2D.exp(stack[sp - 1])
            case .fnLog:
                stack[sp - 1] = Jet2D.log(stack[sp - 1])
            case .fnSqrt:
                stack[sp - 1] = Jet2D.sqrt(stack[sp - 1])
            case .fnSinh:
                stack[sp - 1] = Jet2D.sinh(stack[sp - 1])
            case .fnCosh:
                stack[sp - 1] = Jet2D.cosh(stack[sp - 1])
            case .fnTanh:
                stack[sp - 1] = Jet2D.tanh(stack[sp - 1])
            case .fnAbs:
                stack[sp - 1] = Jet2D.abs(stack[sp - 1])
            }
        }
        return sp > 0 ? stack[0] : .nan
    }

    public func evaluate(_ gx: Double, _ gy: Double) -> Jet2D {
        var stack = Array(repeating: Jet2D(0.0), count: maxStackDepth)
        return evaluate(gx, gy, stack: &stack)
    }

    // MARK: - Lexer & Arena Parser (Depth-Capped, Implicit Multiplication)

    private enum Token: Equatable {
        case number(Double)
        case ident(String)
        case plus, minus, star, slash, caret, lParen, rParen, eof
    }

    private enum ASTNode {
        case number(Double)
        case varGx, varGy, varS
        case unaryNeg(Int)
        case binary(Op, Int, Int)
        case call(Op, Int)
    }

    private static let builtinConstants: [String: Double] = [
        "pi": Double.pi,
        "e": M_E
    ]

    private static let builtinFunctions: [String: Op] = [
        "sin": .fnSin, "cos": .fnCos, "tan": .fnTan,
        "exp": .fnExp, "log": .fnLog, "ln": .fnLog,
        "sqrt": .fnSqrt, "sinh": .fnSinh, "cosh": .fnCosh,
        "tanh": .fnTanh, "abs": .fnAbs
    ]

    private static func tokenize(_ source: String) throws -> [Token] {
        let chars = Array(source)
        let n = chars.count
        var i = 0
        var raw: [Token] = []

        while i < n {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c.isNumber || (c == "." && i + 1 < n && chars[i + 1].isNumber) {
                let start = i
                var hasDot = (c == ".")
                i += 1
                while i < n {
                    let ch = chars[i]
                    if ch.isNumber { i += 1 }
                    else if ch == "." && !hasDot { hasDot = true; i += 1 }
                    else if ch == "e" || ch == "E" {
                        let nextIdx = i + 1
                        if nextIdx < n && (chars[nextIdx].isNumber ||
                           ((chars[nextIdx] == "+" || chars[nextIdx] == "-") && nextIdx + 1 < n && chars[nextIdx + 1].isNumber)) {
                            i += 1
                            if chars[i] == "+" || chars[i] == "-" { i += 1 }
                            while i < n && chars[i].isNumber { i += 1 }
                            break
                        } else {
                            break
                        }
                    } else { break }
                }
                let s = String(chars[start..<i])
                guard let v = Double(s) else { throw ExpressionError("Invalid number '\(s)'", position: start) }
                raw.append(.number(v))
                continue
            }
            if c.isLetter || c == "_" {
                let start = i
                i += 1
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
                raw.append(.ident(String(chars[start..<i])))
                continue
            }
            switch c {
            case "+": raw.append(.plus)
            case "-": raw.append(.minus)
            case "*":
                if i + 1 < n && chars[i + 1] == "*" { raw.append(.caret); i += 1 }
                else { raw.append(.star) }
            case "/": raw.append(.slash)
            case "^": raw.append(.caret)
            case "(": raw.append(.lParen)
            case ")": raw.append(.rParen)
            default: throw ExpressionError("Unexpected character '\(c)'", position: i)
            }
            i += 1
        }
        guard !raw.isEmpty else { throw ExpressionError("Formula cannot be empty") }

        // Insert implicit multiplication (e.g. "2 gx", "(gx - 1)(gy + 1)", "2(gx^2)")
        var out: [Token] = []
        out.reserveCapacity(raw.count + 4)
        for idx in 0..<raw.count {
            let cur = raw[idx]
            if let prev = out.last {
                let prevIsVal: Bool = {
                    switch prev {
                    case .number, .rParen: return true
                    case .ident(let name): return builtinFunctions[name.lowercased()] == nil
                    default: return false
                    }
                }()
                let curStartsVal: Bool = {
                    switch cur {
                    case .ident, .lParen, .number: return true
                    default: return false
                    }
                }()
                if prevIsVal && curStartsVal {
                    out.append(.star)
                }
            }
            out.append(cur)
        }
        out.append(.eof)
        return out
    }

    private struct Parser {
        let tokens: [Token]
        let parameters: [String: Double]
        var pos: Int = 0
        var depth: Int = 0
        let maxDepth: Int = 64
        var nodes: [ASTNode] = []
        var warnings: [String] = []

        mutating func addNode(_ node: ASTNode) -> Int {
            let idx = nodes.count
            nodes.append(node)
            return idx
        }

        func peek() -> Token { pos < tokens.count ? tokens[pos] : .eof }
        mutating func advance() -> Token {
            let t = peek()
            if pos < tokens.count { pos += 1 }
            return t
        }

        mutating func enterDepth() throws {
            depth += 1
            if depth > maxDepth { throw ExpressionError("Expression nesting exceeds limit (\(maxDepth))") }
        }
        mutating func exitDepth() { depth -= 1 }

        mutating func parseExpression() throws -> Int {
            try enterDepth(); defer { exitDepth() }
            var lhs = try parseTerm()
            while true {
                switch peek() {
                case .plus:
                    _ = advance()
                    lhs = addNode(.binary(.add, lhs, try parseTerm()))
                case .minus:
                    _ = advance()
                    lhs = addNode(.binary(.sub, lhs, try parseTerm()))
                default:
                    return lhs
                }
            }
        }

        mutating func parseTerm() throws -> Int {
            try enterDepth(); defer { exitDepth() }
            var lhs = try parseUnary()
            while true {
                switch peek() {
                case .star:
                    _ = advance()
                    lhs = addNode(.binary(.mul, lhs, try parseUnary()))
                case .slash:
                    _ = advance()
                    lhs = addNode(.binary(.div, lhs, try parseUnary()))
                default:
                    return lhs
                }
            }
        }

        mutating func parseUnary() throws -> Int {
            try enterDepth(); defer { exitDepth() }
            switch peek() {
            case .plus:
                _ = advance()
                return try parseUnary()
            case .minus:
                _ = advance()
                return addNode(.unaryNeg(try parseUnary()))
            default:
                return try parsePower()
            }
        }

        mutating func parsePower() throws -> Int {
            try enterDepth(); defer { exitDepth() }
            let base = try parsePrimary()
            if peek() == .caret {
                _ = advance()
                let expNode = try parseUnary()
                return addNode(.binary(.pow, base, expNode))
            }
            return base
        }

        mutating func parsePrimary() throws -> Int {
            try enterDepth(); defer { exitDepth() }
            switch advance() {
            case .number(let v):
                return addNode(.number(v))
            case .ident(let rawName):
                let name = rawName.lowercased()
                if let fnOp = CompiledExpression2D.builtinFunctions[name] {
                    guard advance() == .lParen else { throw ExpressionError("Expected '(' after function '\(rawName)'") }
                    let arg = try parseExpression()
                    guard advance() == .rParen else { throw ExpressionError("Expected closing ')'") }
                    if fnOp == .fnAbs {
                        warnings.append("abs(...) is non-smooth at 0; consider sqrt(s + 1e-6) or s = gx^2 + gy^2.")
                    }
                    return addNode(.call(fnOp, arg))
                }
                if name == "gx" { return addNode(.varGx) }
                if name == "gy" { return addNode(.varGy) }
                if name == "s"  { return addNode(.varS) }
                if let pVal = parameters[rawName] ?? parameters[name] {
                    return addNode(.number(pVal))
                }
                if let cVal = CompiledExpression2D.builtinConstants[name] {
                    return addNode(.number(cVal))
                }
                throw ExpressionError("Unknown variable or parameter '\(rawName)' (use gx, gy, or s)")
            case .lParen:
                let inner = try parseExpression()
                guard advance() == .rParen else { throw ExpressionError("Expected closing ')'") }
                return inner
            case let other:
                throw ExpressionError("Unexpected token '\(other)'")
            }
        }
    }

    private static func emitIterative(
        root: Int,
        nodes: [ASTNode],
        into ops: inout [Op],
        stackCur: inout Int,
        stackMax: inout Int
    ) {
        enum Frame {
            case visit(Int)
            case emitOp(Op, Int) // (op, stackDelta)
        }
        var frames: [Frame] = [.visit(root)]
        while let f = frames.popLast() {
            switch f {
            case .emitOp(let op, let delta):
                ops.append(op)
                stackCur += delta
                if stackCur > stackMax { stackMax = stackCur }
            case .visit(let idx):
                switch nodes[idx] {
                case .number(let c):
                    ops.append(.pushConst(c))
                    stackCur += 1
                    if stackCur > stackMax { stackMax = stackCur }
                case .varGx:
                    ops.append(.pushGx)
                    stackCur += 1
                    if stackCur > stackMax { stackMax = stackCur }
                case .varGy:
                    ops.append(.pushGy)
                    stackCur += 1
                    if stackCur > stackMax { stackMax = stackCur }
                case .varS:
                    ops.append(.pushS)
                    stackCur += 1
                    if stackCur > stackMax { stackMax = stackCur }
                case .unaryNeg(let child):
                    frames.append(.emitOp(.negate, 0))
                    frames.append(.visit(child))
                case .call(let fnOp, let arg):
                    frames.append(.emitOp(fnOp, 0))
                    frames.append(.visit(arg))
                case .binary(let binOp, let lhs, let rhs):
                    frames.append(.emitOp(binOp, -1))
                    frames.append(.visit(rhs))
                    frames.append(.visit(lhs))
                }
            }
        }
    }
}
