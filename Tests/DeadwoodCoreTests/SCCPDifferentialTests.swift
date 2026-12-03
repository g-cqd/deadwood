//  SCCPDifferentialTests.swift
//  deadwood
//
//  Sparse conditional constant propagation (Wegman & Zadeck 1991) against a concrete
//  interpreter. Random loop-free functions declare, assign, shadow and mutate Int and Bool
//  names and branch on them; every branch SCCP calls dead must be one no input takes
//  (soundness), and in functions where every name is one constant, every branch no run takes
//  must be called dead (precision).

import Foundation
import SwiftParser
import SwiftSyntax
import Testing

@testable import DeadwoodCore

// MARK: - Generated programs

private indirect enum GenExpr {
    case int(Int)
    case bool(Bool)
    case name(String)
    case binary(String, GenExpr, GenExpr)
    case not(GenExpr)

    var source: String {
        switch self {
        case .int(let value): value < 0 ? "(\(value))" : "\(value)"
        case .bool(let value): "\(value)"
        case .name(let name): name
        case .binary(let op, let lhs, let rhs): "\(lhs.source) \(op) \(rhs.source)"
        case .not(let operand): "!\(operand.source)"
        }
    }
}

private indirect enum GenStmt {
    case declare(mutable: Bool, name: String, value: GenExpr)
    case assign(name: String, op: String, value: GenExpr)
    case mutate(name: String, method: String)
    case branch(condition: String, value: GenExpr, then: [GenStmt], otherwise: [GenStmt])

    func source(indent: String) -> String {
        switch self {
        case .declare(let mutable, let name, let value):
            return "\(indent)\(mutable ? "var" : "let") \(name) = \(value.source)\n"
        case .assign(let name, let op, let value):
            return "\(indent)\(name) \(op) \(value.source)\n"
        case .mutate(let name, let method):
            return "\(indent)\(name).\(method)()\n"
        case .branch(let condition, let value, let then, let otherwise):
            let inner = indent + "    "
            var text = "\(indent)let \(condition) = \(value.source)\n\(indent)if \(condition) {\n"
            text += then.map { $0.source(indent: inner) }.joined()
            text += "\(inner)print(\(condition))\n\(indent)} else {\n"
            text += otherwise.map { $0.source(indent: inner) }.joined()
            text += "\(inner)print(\(condition))\n\(indent)}\n"
            return text
        }
    }
}

/// Which constructs a generated function may use.
private struct GenerationMode {
    /// Read the parameters `p: Int` and `q: Bool`, whose values SCCP cannot know.
    var readsParameters: Bool
    /// Declare names again in nested and sibling scopes (shadowing), `p` and `q` included.
    var reusesNames: Bool
    /// Assign (`=`, `+=`) and mutate (`toggle()`, `negate()`) `var`s.
    var mutates: Bool
}

private struct ProgramGenerator {
    private struct Binding {
        let isInt: Bool
        let mutable: Bool
    }

    private struct Scope {
        var bindings: [String: Binding] = [:]
        /// Names read in this scope: Swift forbids declaring them here afterwards.
        var read: Set<String> = []
    }

    private var state: UInt64
    private let mode: GenerationMode
    private var scopes: [Scope] = []
    private var conditionCount = 0
    private var freshCount = 0
    /// The name being declared, which its own initializer may not read.
    private var excluded: String?

    init(seed: UInt64, mode: GenerationMode) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        self.mode = mode
    }

    private mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }

    private func lookup(_ name: String) -> Binding? {
        for scope in scopes.reversed() {
            if let binding = scope.bindings[name] { return binding }
        }
        return nil
    }

    private func visible(isInt: Bool, mutable: Bool = false) -> [String] {
        var names: Set<String> = []
        for scope in scopes {
            for (name, binding) in scope.bindings where binding.isInt == isInt {
                names.insert(name)
            }
        }
        return names.filter {
            $0 != excluded && lookup($0)?.isInt == isInt && (!mutable || lookup($0)?.mutable == true)
        }.sorted()
    }

    /// Swift resolves a name read before a declaration of it in an enclosing scope to the outer
    /// declaration, then rejects the declaration: keep the generated programs valid.
    private mutating func markRead(_ name: String) {
        for index in scopes.indices { scopes[index].read.insert(name) }
    }

    private mutating func intAtom() -> GenExpr {
        let names = visible(isInt: true).filter { mode.readsParameters || $0 != "p" }
        if !names.isEmpty, next(3) != 0 {
            let name = names[next(names.count)]
            markRead(name)
            return .name(name)
        }
        return .int(next(7) - 3)
    }

    private mutating func intExpr() -> GenExpr {
        switch next(3) {
        case 0: intAtom()
        default: .binary(next(2) == 0 ? "+" : "-", intAtom(), intAtom())
        }
    }

    private mutating func boolAtom() -> GenExpr {
        let names = visible(isInt: false).filter { mode.readsParameters || $0 != "q" }
        if !names.isEmpty, next(2) == 0 {
            let name = names[next(names.count)]
            markRead(name)
            return .name(name)
        }
        return .bool(next(2) == 0)
    }

    private mutating func boolExpr() -> GenExpr {
        switch next(7) {
        case 0, 1: .binary(["==", "!=", "<", "<=", ">", ">="][next(6)], intAtom(), intAtom())
        case 2, 6: boolAtom()
        case 3: .not(boolAtom())
        case 4: .binary(next(2) == 0 ? "&&" : "||", boolAtom(), boolAtom())
        default: .bool(next(2) == 0)
        }
    }

    /// A name to declare in the current scope: from a small shared pool when names are reused
    /// (so declarations shadow each other), else a fresh one.
    private mutating func declarableName(isInt: Bool) -> String? {
        guard mode.reusesNames else {
            freshCount += 1
            return (isInt ? "x" : "f") + "\(freshCount)"
        }
        let pool = isInt ? ["x", "y", "z", "p"] : ["f", "g", "q"]
        let current = scopes[scopes.count - 1]
        let free = pool.filter { current.bindings[$0] == nil && !current.read.contains($0) }
        return free.isEmpty ? nil : free[next(free.count)]
    }

    /// A condition on `name`: the name itself, or an Int name compared with a literal.
    private mutating func condition(on name: String) -> GenExpr {
        markRead(name)
        guard lookup(name)?.isInt == true else { return next(2) == 0 ? .name(name) : .not(.name(name)) }
        return .binary(["==", "!=", "<", ">="][next(4)], .name(name), .int(next(7) - 3))
    }

    private mutating func branch(depth: Int, value: GenExpr) -> GenStmt {
        let condition = "c\(conditionCount)"
        conditionCount += 1
        scopes[scopes.count - 1].bindings[condition] = Binding(isInt: false, mutable: false)
        let then = block(depth: depth + 1)
        let otherwise = block(depth: depth + 1)
        return .branch(condition: condition, value: value, then: then, otherwise: otherwise)
    }

    /// The write, and half the time a branch on the written name right after it, so that the
    /// write's effect reaches a condition.
    private mutating func writeThenMaybeBranch(_ write: GenStmt, name: String, depth: Int) -> [GenStmt] {
        guard depth < 3, next(2) == 0 else { return [write] }
        return [write, branch(depth: depth, value: condition(on: name))]
    }

    private mutating func statements(depth: Int) -> [GenStmt] {
        switch next(depth >= 3 ? 7 : 9) {
        case 0, 1, 2:
            let isInt = next(2) == 0
            guard let name = declarableName(isInt: isInt) else { return [] }
            // `let x = x` reads the outer `x`; Swift rejects it, so the initializer may not.
            excluded = name
            let value = isInt ? intExpr() : boolExpr()
            excluded = nil
            let mutable = mode.mutates && next(2) == 0
            scopes[scopes.count - 1].bindings[name] = Binding(isInt: isInt, mutable: mutable)
            return [.declare(mutable: mutable, name: name, value: value)]
        case 3, 4:
            guard mode.mutates else { return [] }
            let isInt = next(2) == 0
            let names = visible(isInt: isInt, mutable: true)
            guard !names.isEmpty else { return [] }
            let name = names[next(names.count)]
            let write: GenStmt =
                isInt
                ? .assign(name: name, op: ["=", "+=", "-="][next(3)], value: intExpr())
                : .assign(name: name, op: "=", value: boolExpr())
            return writeThenMaybeBranch(write, name: name, depth: depth)
        case 5, 6:
            guard mode.mutates else { return [] }
            let isInt = next(2) == 0
            let names = visible(isInt: isInt, mutable: true)
            guard !names.isEmpty else { return [] }
            let name = names[next(names.count)]
            let write = GenStmt.mutate(name: name, method: isInt ? "negate" : "toggle")
            return writeThenMaybeBranch(write, name: name, depth: depth)
        default:
            return [branch(depth: depth, value: boolExpr())]
        }
    }

    private mutating func block(depth: Int) -> [GenStmt] {
        scopes.append(Scope())
        defer { scopes.removeLast() }
        var statements: [GenStmt] = []
        for _ in 0..<(1 + next(depth == 0 ? 10 : 4)) {
            statements += self.statements(depth: depth)
        }
        return statements
    }

    mutating func function() -> [GenStmt] {
        scopes = [
            Scope(bindings: ["p": Binding(isInt: true, mutable: false), "q": Binding(isInt: false, mutable: false)])
        ]
        return block(depth: 0)
    }
}

// MARK: - Concrete semantics

private enum Value: Equatable {
    case int(Int)
    case bool(Bool)
}

private struct Interpreter {
    private var scopes: [[String: Value]]
    /// For each condition, the directions the runs took when they reached its `if`.
    private(set) var taken: [String: Set<Bool>] = [:]

    init(p: Int, q: Bool) {
        scopes = [["p": .int(p), "q": .bool(q)]]
    }

    private func read(_ name: String) -> Value {
        for scope in scopes.reversed() {
            if let value = scope[name] { return value }
        }
        fatalError("generated program reads undeclared \(name)")
    }

    private mutating func write(_ name: String, _ value: Value) {
        for index in scopes.indices.reversed() where scopes[index][name] != nil {
            scopes[index][name] = value
            return
        }
        fatalError("generated program writes undeclared \(name)")
    }

    private func evaluate(_ expression: GenExpr) -> Value {
        switch expression {
        case .int(let value): return .int(value)
        case .bool(let value): return .bool(value)
        case .name(let name): return read(name)
        case .not(let operand):
            guard case .bool(let value) = evaluate(operand) else { fatalError("! on Int") }
            return .bool(!value)
        case .binary(let op, let lhs, let rhs):
            switch (evaluate(lhs), evaluate(rhs)) {
            case (.int(let a), .int(let b)):
                switch op {
                case "+": return .int(a + b)
                case "-": return .int(a - b)
                case "==": return .bool(a == b)
                case "!=": return .bool(a != b)
                case "<": return .bool(a < b)
                case "<=": return .bool(a <= b)
                case ">": return .bool(a > b)
                default: return .bool(a >= b)
                }
            case (.bool(let a), .bool(let b)):
                return .bool(op == "&&" ? a && b : a || b)
            default:
                fatalError("mixed operands")
            }
        }
    }

    mutating func run(_ statements: [GenStmt]) {
        scopes.append([:])
        defer { scopes.removeLast() }
        for statement in statements {
            switch statement {
            case .declare(_, let name, let value):
                let result = evaluate(value)
                scopes[scopes.count - 1][name] = result
            case .assign(let name, let op, let value):
                let right = evaluate(value)
                switch (op, read(name), right) {
                case ("+=", .int(let a), .int(let b)): write(name, .int(a + b))
                case ("-=", .int(let a), .int(let b)): write(name, .int(a - b))
                default: write(name, right)
                }
            case .mutate(let name, _):
                switch read(name) {
                case .int(let value): write(name, .int(-value))
                case .bool(let value): write(name, .bool(!value))
                }
            case .branch(let condition, let value, let then, let otherwise):
                guard case .bool(let direction) = evaluate(value) else { fatalError("Int condition") }
                scopes[scopes.count - 1][condition] = .bool(direction)
                taken[condition, default: []].insert(direction)
                run(direction ? then : otherwise)
            }
        }
    }
}

// MARK: - Harness

private final class FunctionFinder: SyntaxVisitor {
    var function: FunctionDeclSyntax?

    init() { super.init(viewMode: .sourceAccurate) }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        if function == nil { function = node }
        return .skipChildren
    }
}

private func deadBranches(of statements: [GenStmt]) -> (source: String, dead: [DeadBranch]) {
    let body = statements.map { $0.source(indent: "    ") }.joined()
    let source = "func test(p: Int, q: Bool) -> Int {\n\(body)    return 0\n}\n"
    let tree = foldedTree(Parser.parse(source: source))
    let finder = FunctionFinder()
    finder.walk(tree)
    let converter = SourceLocationConverter(fileName: "test.swift", tree: tree)
    let cfg = CFGBuilder(file: "test.swift", converter: converter).buildCFG(from: finder.function!)
    return (source, SCCPAnalysis().analyze(cfg).deadBranches)
}

/// The condition's name: the CFG keeps the trivia after it.
private func conditionName(_ branch: DeadBranch) -> String {
    branch.condition.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Directions each run takes, for every input of the parameters.
private func takenDirections(of statements: [GenStmt]) -> [String: Set<Bool>] {
    var taken: [String: Set<Bool>] = [:]
    for p in -3...6 {
        for q in [false, true] {
            var interpreter = Interpreter(p: p, q: q)
            interpreter.run(statements)
            taken.merge(interpreter.taken) { $0.union($1) }
        }
    }
    return taken
}

@Suite("SCCP against a concrete interpreter")
struct SCCPDifferentialTests {
    @Test("A branch SCCP calls dead is one no input takes, with shadowing, parameters and mutation")
    func deadBranchesAreNeverTaken() {
        // Every combination: shadowing alone leaves few names SCCP may track, so mutation and
        // parameter reads are also tried over fresh names.
        let modes = [false, true].flatMap { reads in
            [false, true].flatMap { reuses in
                [false, true].map { GenerationMode(readsParameters: reads, reusesNames: reuses, mutates: $0) }
            }
        }
        var reported = 0
        var unsound = 0
        for seed in 0..<2400 {
            var generator = ProgramGenerator(seed: UInt64(seed), mode: modes[seed % modes.count])
            let program = generator.function()
            let (source, dead) = deadBranches(of: program)
            let taken = takenDirections(of: program)
            reported += dead.count
            for branch in dead {
                let direction = branch.deadBranch == .trueBranch
                guard taken[conditionName(branch)]?.contains(direction) == true else { continue }
                unsound += 1
                if unsound <= 3 {
                    Issue.record(
                        "seed \(seed): \(conditionName(branch))'s \(branch.deadBranch) called dead but taken\n\(source)"
                    )
                }
            }
        }
        #expect(unsound == 0)
        #expect(reported > 1000, "the programs must give SCCP branches to fold: \(reported)")
    }

    @Test("Where every name is one constant, every branch no run takes is called dead")
    func everyUntakenConstantBranchIsFound() {
        let mode = GenerationMode(readsParameters: false, reusesNames: false, mutates: false)
        var expected = 0
        var missed = 0
        var spurious = 0
        for seed in 0..<300 {
            var generator = ProgramGenerator(seed: UInt64(1000 + seed), mode: mode)
            let program = generator.function()
            let (source, dead) = deadBranches(of: program)
            let taken = takenDirections(of: program)
            let found = Set(dead.map { "\(conditionName($0)) \($0.deadBranch == .trueBranch)" })
            for (condition, directions) in taken where directions.count == 1 {
                expected += 1
                let untaken = "\(condition) \(!directions.first!)"
                if !found.contains(untaken) {
                    missed += 1
                    if missed <= 3 { Issue.record("seed \(1000 + seed): missed \(untaken)\n\(source)") }
                }
            }
            for entry in found {
                let parts = entry.split(separator: " ")
                let condition = String(parts[0])
                let deadDirection = parts[1] == "true"
                // A branch no run reaches is dead both ways; one a run takes must not be reported.
                guard taken[condition]?.contains(deadDirection) == true else { continue }
                spurious += 1
                if spurious <= 3 { Issue.record("seed \(1000 + seed): \(entry) reported but taken\n\(source)") }
            }
        }
        #expect(missed == 0)
        #expect(spurious == 0)
        #expect(expected > 200, "the programs must reach branches: \(expected)")
    }
}

@Suite("SCCP integer arithmetic")
struct SCCPArithmeticTests {
    private func analyze(_ body: String) -> SCCPResult {
        let source = "func test() -> Int {\n\(body)\n    return 0\n}\n"
        let tree = foldedTree(Parser.parse(source: source))
        let finder = FunctionFinder()
        finder.walk(tree)
        let converter = SourceLocationConverter(fileName: "test.swift", tree: tree)
        let cfg = CFGBuilder(file: "test.swift", converter: converter).buildCFG(from: finder.function!)
        return SCCPAnalysis().analyze(cfg)
    }

    @Test(
        "Arithmetic that traps at run time folds to no constant instead of trapping the analyzer",
        arguments: [
            "let a = 9223372036854775807\n    let b = a + 1",
            "let a = -9223372036854775807\n    let b = a - 2",
            "let a = 4611686018427387904\n    let b = a * 2",
            "let a = -9223372036854775807 - 1\n    let b = a / -1",
            "let a = -9223372036854775807 - 1\n    let b = a % -1",
            "let a = -9223372036854775807 - 1\n    let b = -a",
        ]
    )
    func overflowIsNotAConstant(body: String) {
        let result = analyze(body + "\n    let c = b > 0\n    if c {\n        print(c)\n    }")
        #expect(result.variableValues["b"] == .bottom)
        #expect(result.deadBranches.isEmpty)
    }

    @Test("A plain assignment defines its variable like an initializer")
    func assignmentDefinesTheVariable() {
        let result = analyze("var x = 1\n    x = 1\n    let c = x == 1\n    if c {\n        print(c)\n    }")
        #expect(result.variableValues["x"] == .constant(.int(1)))
        #expect(result.deadBranches.count == 1)
        let changed = analyze("var x = 1\n    x = 2\n    let c = x == 1\n    if c {\n        print(c)\n    }")
        #expect(changed.variableValues["x"] == .bottom)
        #expect(changed.deadBranches.isEmpty)
    }
}
