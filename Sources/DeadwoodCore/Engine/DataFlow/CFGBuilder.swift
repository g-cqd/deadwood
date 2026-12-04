internal import AemiText
import SwiftSyntax
import SymbolFacts

//  Lifted from SwiftStaticAnalysis (MIT) — UnusedCodeDetector/DataFlow/CFGBuilder.swift.

#if canImport(FoundationEssentials)
    import FoundationEssentials
#else
    import Foundation
#endif

// MARK: - VariableID

/// A unique identifier for a variable that includes scope context, so
/// shadowed variables in nested blocks stay distinguishable.
struct VariableID: Hashable, Sendable, CustomStringConvertible, Comparable {
    /// The variable name.
    let name: String

    /// The scope nesting depth (0 = function level).
    let scopeDepth: Int

    /// The line where this variable was declared (if known).
    let declarationLine: Int?

    init(name: String, scopeDepth: Int = 0, declarationLine: Int? = nil) {
        self.name = name
        self.scopeDepth = scopeDepth
        self.declarationLine = declarationLine
    }

    var description: String {
        if let line = declarationLine {
            return "\(name)@\(scopeDepth):\(line)"
        }
        return "\(name)@\(scopeDepth)"
    }

    static func < (lhs: VariableID, rhs: VariableID) -> Bool {
        if lhs.name != rhs.name {
            return lhs.name < rhs.name
        }
        if lhs.scopeDepth != rhs.scopeDepth {
            return lhs.scopeDepth < rhs.scopeDepth
        }
        return (lhs.declarationLine ?? 0) < (rhs.declarationLine ?? 0)
    }
}

// MARK: - BlockID

/// A unique identifier for a basic block.
struct BlockID: Hashable, Sendable, CustomStringConvertible {
    static let entry = Self("entry")
    static let exit = Self("exit")

    let value: String

    init(_ value: String) {
        self.value = value
    }

    var description: String { value }
}

// MARK: - CFGStatement

/// A statement in the CFG with its source location and use/def sets.
struct CFGStatement: Sendable {
    /// The syntax node.
    let syntax: Syntax

    /// Source location.
    let location: SourceLocation

    /// Variables read by the statement (filled in by the one-pass body
    /// use/def walk after CFG construction).
    var uses: Set<VariableID>

    /// Variables written by the statement.
    var defs: Set<VariableID>

    init(
        syntax: Syntax,
        location: SourceLocation,
        uses: Set<VariableID>,
        defs: Set<VariableID>
    ) {
        self.syntax = syntax
        self.location = location
        self.uses = uses
        self.defs = defs
    }

    /// The trimmed source text when it fits within `maxLength` characters;
    /// nil otherwise. The data-flow passes capture the RHS of small
    /// assignments as an opaque string.
    func shortDescription(maxLength: Int) -> String? {
        let text = syntax.description.trimmedWhitespaceAndNewlines
        return text.count < maxLength ? text : nil
    }
}

// MARK: - Terminator

/// A terminator instruction for a basic block.
enum Terminator: Sendable {
    /// Unconditional branch to another block.
    case branch(BlockID)

    /// Conditional branch based on a condition.
    case conditionalBranch(condition: String, trueTarget: BlockID, falseTarget: BlockID)

    /// Switch statement with multiple targets.
    case `switch`(expression: String, cases: [(pattern: String, target: BlockID)], default: BlockID?)

    /// Return from function.
    case `return`(expression: String?)

    /// Throw an error.
    case `throw`(expression: String)

    /// Fall through to the next case block.
    case `fallthrough`(BlockID)

    /// Break from loop or switch.
    case `break`(target: BlockID?)

    /// Continue to next loop iteration.
    case `continue`(target: BlockID?)

    /// Unreachable (after fatalError and friends).
    case unreachable
}

// MARK: - BasicBlock

/// A basic block in the control flow graph.
struct BasicBlock: Identifiable, Sendable {
    /// Unique identifier.
    let id: BlockID

    /// Statements in this block (in order).
    var statements: [CFGStatement]

    /// The terminator instruction.
    var terminator: Terminator?

    /// Successor block IDs.
    var successors: [BlockID]

    /// Predecessor block IDs.
    var predecessors: [BlockID]

    /// Variables used before being defined in this block.
    var use: Set<VariableID>

    /// Variables defined in this block.
    var def: Set<VariableID>

    /// Live variables at block entry (computed by analysis).
    var liveIn: Set<VariableID>

    /// Live variables at block exit (computed by analysis).
    var liveOut: Set<VariableID>

    /// Whether this block carries a loop condition. `while true { ... }`
    /// intentionally never takes its exit edge — the dead-branch pass must
    /// not flag the infinite-loop idiom.
    var isLoopHeader: Bool

    init(id: BlockID) {
        self.id = id
        statements = []
        terminator = nil
        successors = []
        predecessors = []
        use = []
        def = []
        liveIn = []
        liveOut = []
        isLoopHeader = false
    }
}

// MARK: - ControlFlowGraph

/// Control flow graph for one function body.
struct ControlFlowGraph: Sendable {
    /// All basic blocks indexed by ID.
    var blocks: [BlockID: BasicBlock]

    /// Entry block ID.
    let entryBlock: BlockID

    /// Exit block ID.
    let exitBlock: BlockID

    /// Function name.
    let functionName: String

    /// Source file.
    let file: String

    /// Block order for iteration (insertion order).
    var blockOrder: [BlockID]

    /// Reverse postorder for efficient iteration.
    var reversePostOrder: [BlockID]

    /// Edges an error thrown in a `do` body takes to its `catch` clauses.
    /// They are also in `successors`, but no terminator names them, so a
    /// pass that follows terminators must follow these as well.
    var exceptionalEdges: [BlockID: [BlockID]] = [:]

    /// Variables the CFG writes to without placing the write: assigned
    /// inside a closure or a nested function, passed `inout` (`&x`), or a
    /// `var` a method is called on (`flag.toggle()` may be mutating).
    /// Their value at any point is unknown.
    var unmodeledWrites: Set<String> = []

    /// Names whose every reference in the body is to one local declaration:
    /// a single `let`/`var` binding, read only inside its scope and after it.
    /// Values are kept per name, so any other name (a parameter, a property,
    /// a global, or one that two declarations share) is varying: Wegman &
    /// Zadeck start what is defined outside the procedure at bottom.
    var trackedNames: Set<String> = []

    init(functionName: String, file: String) {
        self.functionName = functionName
        self.file = file
        entryBlock = .entry
        exitBlock = .exit
        blocks = [
            .entry: BasicBlock(id: .entry),
            .exit: BasicBlock(id: .exit),
        ]
        blockOrder = [.entry]
        reversePostOrder = []
    }

    /// Add a block to the CFG.
    mutating func addBlock(_ block: BasicBlock) {
        blocks[block.id] = block
        blockOrder.append(block.id)
    }

    /// Add an edge between blocks.
    mutating func addEdge(from: BlockID, to: BlockID) {
        blocks[from]?.successors.append(to)
        blocks[to]?.predecessors.append(from)
    }

    /// Add an edge a thrown error takes.
    mutating func addExceptionalEdge(from: BlockID, to: BlockID) {
        addEdge(from: from, to: to)
        exceptionalEdges[from, default: []].append(to)
    }

    /// Compute the reverse postorder traversal from the entry block.
    mutating func computeReversePostOrder() {
        var visited = Set<BlockID>()
        var postOrder: [BlockID] = []

        func dfs(_ blockID: BlockID) {
            guard !visited.contains(blockID) else { return }
            visited.insert(blockID)

            if let block = blocks[blockID] {
                for successor in block.successors {
                    dfs(successor)
                }
            }
            postOrder.append(blockID)
        }

        dfs(entryBlock)
        reversePostOrder = postOrder.reversed()
    }
}

// MARK: - CFGBuilder

/// Builds a control flow graph from Swift function declarations.
final class CFGBuilder: SyntaxVisitor {
    /// Source location converter.
    private let converter: SourceLocationConverter

    /// File path.
    private let file: String

    /// Current CFG being built.
    private var cfg: ControlFlowGraph

    /// Current block being populated.
    private var currentBlockID: BlockID

    /// Block counter for generating unique IDs.
    private var blockCounter: Int = 0

    /// Stack of loop headers for break/continue.
    private var loopStack: [(header: BlockID, exit: BlockID, id: String)] = []

    /// Stack of switch exit blocks.
    private var switchStack: [BlockID] = []

    /// Where each registered statement lives, keyed by its syntax node id.
    /// One post-construction walk of the whole body attributes use/def sets
    /// to these slots instead of running a fresh extractor per statement.
    private var statementRegistry: [SyntaxIdentifier: (block: BlockID, index: Int)] = [:]

    init(file: String, converter: SourceLocationConverter) {
        self.file = file
        self.converter = converter
        cfg = ControlFlowGraph(functionName: "", file: file)
        currentBlockID = .entry
        super.init(viewMode: .sourceAccurate)
    }

    /// Build a CFG for a function declaration.
    func buildCFG(from function: FunctionDeclSyntax) -> ControlFlowGraph {
        resetAndBuild(name: function.name.text, body: function.body)
    }

    /// Build a CFG for an initializer declaration.
    func buildCFG(from initializer: InitializerDeclSyntax) -> ControlFlowGraph {
        resetAndBuild(name: "init", body: initializer.body)
    }

    // MARK: - Private

    private func resetAndBuild(name: String, body: CodeBlockSyntax?) -> ControlFlowGraph {
        cfg = ControlFlowGraph(functionName: name, file: file)
        currentBlockID = .entry
        blockCounter = 0
        loopStack = []
        switchStack = []
        statementRegistry = [:]

        if let body {
            processCodeBlock(body)
        }

        // Connect the current block to exit if not already terminated.
        if cfg.blocks[currentBlockID]?.terminator == nil {
            cfg.addEdge(from: currentBlockID, to: .exit)
            cfg.blocks[currentBlockID]?.terminator = .return(expression: nil)
        }

        if let body {
            let writes = UnmodeledWriteCollector(viewMode: .sourceAccurate)
            writes.walk(body)
            cfg.unmodeledWrites = writes.names
            let locals = LocalNameResolver(viewMode: .sourceAccurate)
            locals.walk(body)
            cfg.trackedNames = locals.trackedNames
        }

        applyUseDef(body: body)
        cfg.computeReversePostOrder()
        computeUseDef()

        return cfg
    }

    /// One walk of the whole function body attributes use/def sets to every
    /// registered statement (statement-boundary stack in the walker) — the
    /// old shape ran a fresh extractor sub-tree walk per statement.
    private func applyUseDef(body: CodeBlockSyntax?) {
        guard let body, !statementRegistry.isEmpty else { return }

        var targets: [SyntaxIdentifier: Int] = [:]
        targets.reserveCapacity(statementRegistry.count)
        var slots: [(block: BlockID, index: Int)] = []
        slots.reserveCapacity(statementRegistry.count)
        for (id, place) in statementRegistry {
            targets[id] = slots.count
            slots.append(place)
        }

        let walker = BodyUseDefWalker(targets: targets)
        walker.walk(body)

        for (slot, place) in slots.enumerated() {
            cfg.blocks[place.block]?.statements[place.index].uses = walker.results[slot].uses
            cfg.blocks[place.block]?.statements[place.index].defs = walker.results[slot].defs
        }
    }

    // MARK: - Block management

    private func newBlock() -> BlockID {
        blockCounter += 1
        let id = BlockID("block_\(blockCounter)")
        cfg.addBlock(BasicBlock(id: id))
        return id
    }

    private func switchToBlock(_ id: BlockID) {
        currentBlockID = id
    }

    /// Ends the current block with a jump to `target`.
    private func jump(to target: BlockID) {
        cfg.addEdge(from: currentBlockID, to: target)
        cfg.blocks[currentBlockID]?.terminator = .branch(target)
    }

    /// Ends the current block with a jump to `target`, unless what it holds (a return, a break) already ended it.
    private func fallThrough(to target: BlockID) {
        guard cfg.blocks[currentBlockID]?.terminator == nil else { return }
        jump(to: target)
    }

    /// Ends `block` with a two-way branch on `condition`: to `trueTarget` when it holds, else to `falseTarget`.
    private func branch(_ block: BlockID, on condition: String, then trueTarget: BlockID, else falseTarget: BlockID) {
        cfg.blocks[block]?.terminator = .conditionalBranch(
            condition: condition,
            trueTarget: trueTarget,
            falseTarget: falseTarget
        )
        cfg.addEdge(from: block, to: trueTarget)
        cfg.addEdge(from: block, to: falseTarget)
    }

    // MARK: - Statement processing

    private func processCodeBlock(_ block: CodeBlockSyntax) {
        for statement in block.statements {
            processStatement(statement.item)
        }
    }

    private func processStatement(_ item: CodeBlockItemSyntax.Item) {
        switch item {
        case .stmt(let stmt):
            processStmt(stmt)

        case .decl(let decl):
            addStatementToCurrentBlock(Syntax(decl))

        case .expr(let expr):
            // If/switch expressions used as statements still branch.
            if let ifExpr = expr.as(IfExprSyntax.self) {
                processIfStatement(ifExpr)
            } else if let switchExpr = expr.as(SwitchExprSyntax.self) {
                processSwitchStatement(switchExpr)
            } else {
                addStatementToCurrentBlock(Syntax(expr))
            }
        }
    }

    private func processStmt(_ stmt: StmtSyntax) {
        // One kind switch rather than a cast per kind of statement.
        switch stmt.as(StmtSyntaxEnum.self) {
        case .expressionStmt(let statement):
            if let ifExpr = statement.expression.as(IfExprSyntax.self) {
                processIfStatement(ifExpr)
            } else if let switchExpr = statement.expression.as(SwitchExprSyntax.self) {
                processSwitchStatement(switchExpr)
            } else {
                addStatementToCurrentBlock(Syntax(stmt))
            }
        case .guardStmt(let statement): processGuardStatement(statement)
        case .forStmt(let statement): processForStatement(statement)
        case .whileStmt(let statement): processWhileStatement(statement)
        case .repeatStmt(let statement): processRepeatWhileStatement(statement)
        case .returnStmt(let statement): processReturnStatement(statement)
        case .throwStmt(let statement): processThrowStatement(statement)
        case .breakStmt(let statement): processBreakStatement(statement)
        case .continueStmt(let statement): processContinueStatement(statement)
        case .fallThroughStmt(let statement): processFallthroughStatement(statement)
        case .doStmt(let statement): processDoStatement(statement)
        default: addStatementToCurrentBlock(Syntax(stmt))
        }
    }

    // MARK: - Control flow statements

    private func processIfStatement(_ ifStmt: IfExprSyntax) {
        let conditionText = ifStmt.conditions.description
        addStatementToCurrentBlock(Syntax(ifStmt.conditions))

        let thenBlock = newBlock()
        let elseBlock = newBlock()
        let mergeBlock = newBlock()

        branch(currentBlockID, on: conditionText, then: thenBlock, else: elseBlock)

        switchToBlock(thenBlock)
        processCodeBlock(ifStmt.body)
        fallThrough(to: mergeBlock)

        switchToBlock(elseBlock)
        if let elseBody = ifStmt.elseBody {
            switch elseBody {
            case .codeBlock(let block):
                processCodeBlock(block)

            case .ifExpr(let elseIf):
                processIfStatement(elseIf)
            }
        }
        fallThrough(to: mergeBlock)

        switchToBlock(mergeBlock)
    }

    private func processGuardStatement(_ guardStmt: GuardStmtSyntax) {
        let conditionText = guardStmt.conditions.description
        addStatementToCurrentBlock(Syntax(guardStmt.conditions))

        let elseBlock = newBlock()
        let continueBlock = newBlock()

        branch(currentBlockID, on: conditionText, then: continueBlock, else: elseBlock)

        switchToBlock(elseBlock)
        processCodeBlock(guardStmt.body)
        // Guard else must exit scope; recover gracefully if it doesn't.
        if cfg.blocks[currentBlockID]?.terminator == nil {
            cfg.addEdge(from: currentBlockID, to: .exit)
            cfg.blocks[currentBlockID]?.terminator = .unreachable
        }

        switchToBlock(continueBlock)
    }

    private func processForStatement(_ forStmt: ForStmtSyntax) {
        processPreTestLoop(
            test: Syntax(forStmt.sequence),
            condition: "for \(forStmt.pattern.description) in \(forStmt.sequence.description)",
            body: forStmt.body
        )
    }

    private func processWhileStatement(_ whileStmt: WhileStmtSyntax) {
        processPreTestLoop(
            test: Syntax(whileStmt.conditions),
            condition: whileStmt.conditions.description,
            body: whileStmt.body
        )
    }

    /// A loop that tests before each pass (`for`, `while`): a header holding `test` that branches on `condition` into
    /// `body` or out, and the body's end back to the header.
    private func processPreTestLoop(test: Syntax, condition: String, body: CodeBlockSyntax) {
        let loopID = "loop_\(blockCounter)"
        let headerBlock = newBlock()
        let bodyBlock = newBlock()
        let exitBlock = newBlock()

        jump(to: headerBlock)

        switchToBlock(headerBlock)
        cfg.blocks[headerBlock]?.isLoopHeader = true
        addStatementToCurrentBlock(test)
        branch(headerBlock, on: condition, then: bodyBlock, else: exitBlock)

        loopStack.append((header: headerBlock, exit: exitBlock, id: loopID))

        switchToBlock(bodyBlock)
        processCodeBlock(body)
        fallThrough(to: headerBlock)

        loopStack.removeLast()
        switchToBlock(exitBlock)
    }

    private func processRepeatWhileStatement(_ repeatStmt: RepeatStmtSyntax) {
        let loopID = "loop_\(blockCounter)"
        let bodyBlock = newBlock()
        let conditionBlock = newBlock()
        let exitBlock = newBlock()

        jump(to: bodyBlock)

        loopStack.append((header: bodyBlock, exit: exitBlock, id: loopID))

        switchToBlock(bodyBlock)
        processCodeBlock(repeatStmt.body)
        fallThrough(to: conditionBlock)

        loopStack.removeLast()

        switchToBlock(conditionBlock)
        cfg.blocks[conditionBlock]?.isLoopHeader = true
        let conditionText = repeatStmt.condition.description
        addStatementToCurrentBlock(Syntax(repeatStmt.condition))
        branch(conditionBlock, on: conditionText, then: bodyBlock, else: exitBlock)

        switchToBlock(exitBlock)
    }

    private func processSwitchStatement(_ switchStmt: SwitchExprSyntax) {
        let exitBlock = newBlock()
        switchStack.append(exitBlock)

        addStatementToCurrentBlock(Syntax(switchStmt.subject))

        var caseBlocks: [(pattern: String, target: BlockID)] = []
        var defaultBlock: BlockID?

        for caseItem in switchStmt.cases {
            switch caseItem {
            case .switchCase(let switchCase):
                let caseBlock = newBlock()
                if let label = switchCase.label.as(SwitchCaseLabelSyntax.self) {
                    caseBlocks.append((pattern: label.caseItems.description, target: caseBlock))
                } else if switchCase.label.is(SwitchDefaultLabelSyntax.self) {
                    defaultBlock = caseBlock
                }

            case .ifConfigDecl:
                break
            }
        }

        cfg.blocks[currentBlockID]?.terminator = .switch(
            expression: switchStmt.subject.description,
            cases: caseBlocks,
            default: defaultBlock
        )

        for (_, target) in caseBlocks {
            cfg.addEdge(from: currentBlockID, to: target)
        }
        if let defaultBlock {
            cfg.addEdge(from: currentBlockID, to: defaultBlock)
        }

        for caseItem in switchStmt.cases {
            switch caseItem {
            case .switchCase(let switchCase):
                let caseBlock: BlockID
                if let label = switchCase.label.as(SwitchCaseLabelSyntax.self) {
                    let pattern = label.caseItems.description
                    caseBlock = caseBlocks.first { $0.pattern == pattern }?.target ?? newBlock()
                } else if switchCase.label.is(SwitchDefaultLabelSyntax.self) {
                    caseBlock = defaultBlock ?? newBlock()
                } else {
                    continue
                }

                switchToBlock(caseBlock)
                for statement in switchCase.statements {
                    processStatement(statement.item)
                }

                fallThrough(to: exitBlock)

            case .ifConfigDecl:
                break
            }
        }

        switchStack.removeLast()
        switchToBlock(exitBlock)
    }

    private func processReturnStatement(_ returnStmt: ReturnStmtSyntax) {
        leave(Syntax(returnStmt), as: .return(expression: returnStmt.expression?.description))
    }

    private func processThrowStatement(_ throwStmt: ThrowStmtSyntax) {
        leave(Syntax(throwStmt), as: .throw(expression: throwStmt.expression.description))
    }

    /// Ends the current block at the function's exit with `terminator`, `statement` (the return or throw) its last.
    private func leave(_ statement: Syntax, as terminator: Terminator) {
        addStatementToCurrentBlock(statement)
        end(with: terminator, to: .exit)
    }

    /// Ends the current block with `terminator`, and an edge to `target` where the jump has one (a `break` or
    /// `continue` whose loop was not found has none).
    private func end(with terminator: Terminator, to target: BlockID?) {
        if let target {
            cfg.addEdge(from: currentBlockID, to: target)
        }
        cfg.blocks[currentBlockID]?.terminator = terminator
    }

    private func processBreakStatement(_ breakStmt: BreakStmtSyntax) {
        addStatementToCurrentBlock(Syntax(breakStmt))

        let target: BlockID? =
            if let label = breakStmt.label {
                loopStack.first { $0.id == label.text }?.exit ?? switchStack.last
            } else if !switchStack.isEmpty {
                switchStack.last
            } else if let loop = loopStack.last {
                loop.exit
            } else {
                nil
            }

        end(with: .break(target: target), to: target)
    }

    private func processContinueStatement(_ continueStmt: ContinueStmtSyntax) {
        addStatementToCurrentBlock(Syntax(continueStmt))

        let target: BlockID? =
            if let label = continueStmt.label {
                loopStack.first { $0.id == label.text }?.header
            } else {
                loopStack.last?.header
            }

        end(with: .continue(target: target), to: target)
    }

    private func processFallthroughStatement(_ fallthroughStmt: FallThroughStmtSyntax) {
        addStatementToCurrentBlock(Syntax(fallthroughStmt))
        // Create the successor FIRST, then assign. `newBlock()` mutates
        // `cfg.blocks` (it inserts the new block), so evaluating it inside the
        // `cfg.blocks[currentBlockID]?.terminator = …` subscript-modify is an
        // overlapping exclusive access to `cfg.blocks` — a runtime exclusivity
        // trap that aborts the process on any `fallthrough` (SIGABRT / exit
        // 134, seen on real code). Hoisting the call removes the overlap.
        let fallthroughTarget = newBlock()
        // The fallthrough target is connected when the next case processes.
        cfg.blocks[currentBlockID]?.terminator = .fallthrough(fallthroughTarget)
    }

    /// Any block of the `do` body may throw, so each has an exceptional
    /// edge to every `catch`; the body's normal exit and every `catch` that
    /// falls through meet after the statement.
    private func processDoStatement(_ doStmt: DoStmtSyntax) {
        let entryBlock = currentBlockID
        let firstBodyBlock = cfg.blockOrder.count
        processCodeBlock(doStmt.body)
        guard !doStmt.catchClauses.isEmpty else { return }

        let throwingBlocks = [entryBlock] + cfg.blockOrder[firstBodyBlock...]
        let mergeBlock = newBlock()
        fallThrough(to: mergeBlock)

        for catchClause in doStmt.catchClauses {
            let catchBlock = newBlock()
            for block in throwingBlocks {
                cfg.addExceptionalEdge(from: block, to: catchBlock)
            }
            switchToBlock(catchBlock)
            processCodeBlock(catchClause.body)
            fallThrough(to: mergeBlock)
        }

        switchToBlock(mergeBlock)
    }

    // MARK: - Statement addition

    private func addStatementToCurrentBlock(_ syntax: Syntax) {
        let loc = converter.location(for: syntax.positionAfterSkippingLeadingTrivia)
        let location = SourceLocation(file: file, line: loc.line, column: loc.column, offset: 0)

        // Use/def sets start empty; the single body walk fills them in.
        let statement = CFGStatement(syntax: syntax, location: location, uses: [], defs: [])
        let index = cfg.blocks[currentBlockID]?.statements.count ?? 0
        cfg.blocks[currentBlockID]?.statements.append(statement)
        statementRegistry[syntax.id] = (currentBlockID, index)
    }

    // MARK: - USE/DEF computation

    private func computeUseDef() {
        for id in cfg.blockOrder {
            guard var block = cfg.blocks[id] else { continue }

            var use = Set<VariableID>()
            var def = Set<VariableID>()
            var defNames = Set<String>()

            for statement in block.statements {
                // USE = variables used before being defined, by name — a
                // variable used at one scope but defined at another still
                // counts as defined-before-use.
                for usedVar in statement.uses where !defNames.contains(usedVar.name) {
                    use.insert(usedVar)
                }
                def.formUnion(statement.defs)
                defNames.formUnion(statement.defs.map(\.name))
            }

            block.use = use
            block.def = def
            cfg.blocks[id] = block
        }
    }
}

// MARK: - BodyUseDefWalker

/// One-pass use/def attribution for a whole function body.
///
/// The CFG builder registers every statement it adds (any syntax node kind
/// can be a statement root: expressions, declarations, condition lists,
/// return/throw/... statements). This walker visits the body once,
/// maintaining a statement-boundary stack: entering a registered node
/// pushes its slot, and every use/def recorded while it is on top belongs
/// to that statement. Recordings outside any registered subtree are
/// discarded — exactly the nodes the per-statement extractor never walked.
///
/// The use/def semantics replicate the retired per-statement
/// `UseDefExtractor`: closures are handled conservatively (everything
/// referenced inside counts as used — potential captures), assignments
/// def their DeclRef LHS without reading it, and compound assignments both
/// read and write.
private final class BodyUseDefWalker: SyntaxAnyVisitor {
    /// Registered statement roots: syntax node id → result slot.
    private let targets: [SyntaxIdentifier: Int]

    /// Accumulated use/def sets per slot.
    private(set) var results: [(uses: Set<VariableID>, defs: Set<VariableID>)]

    /// Statement-boundary stack (slots of the registered nodes currently
    /// being traversed, with the node id so leaving is an O(1) compare;
    /// registered subtrees are disjoint, so this rarely holds more than
    /// one entry).
    private var frameStack: [(slot: Int, nodeID: SyntaxIdentifier)] = []

    /// Scope nesting depth (the CFG attribution level is always 0).
    private let scopeDepth = 0

    init(targets: [SyntaxIdentifier: Int]) {
        self.targets = targets
        results = Array(repeating: ([], []), count: targets.count)
        super.init(viewMode: .sourceAccurate)
    }

    // MARK: - Statement boundaries

    private func enterStatement(_ node: some SyntaxProtocol) {
        if let slot = targets[node.id] {
            frameStack.append((slot: slot, nodeID: node.id))
        }
    }

    private func leaveStatement(_ node: some SyntaxProtocol) {
        if let top = frameStack.last, top.nodeID == node.id {
            frameStack.removeLast()
        }
    }

    private func recordUse(_ variable: VariableID) {
        if let top = frameStack.last {
            results[top.slot].uses.insert(variable)
        }
    }

    private func recordDef(_ variable: VariableID) {
        if let top = frameStack.last {
            results[top.slot].defs.insert(variable)
        }
    }

    override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        return .visitChildren
    }

    override func visitAnyPost(_ node: Syntax) {
        leaveStatement(node)
    }

    // Tokens are never statement roots and never contribute uses or defs:
    // skipping them here removes the visitAny round-trip for roughly half
    // of all nodes.
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        .skipChildren
    }

    override func visitPost(_ node: TokenSyntax) {}

    // MARK: - Variable references (reads)

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        recordUse(VariableID(name: node.baseName.text, scopeDepth: scopeDepth))
        return .visitChildren
    }

    override func visitPost(_ node: DeclReferenceExprSyntax) {
        leaveStatement(node)
    }

    // MARK: - Variable bindings (writes)

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        // A binding with no initializer (`let response: T`, assigned on each path later) declares a
        // variable and stores no value, so it is not a def: reporting it as overwritten was wrong.
        if node.initializer != nil {
            extractDefsFromPattern(node.pattern)
        }
        return .visitChildren
    }

    override func visitPost(_ node: PatternBindingSyntax) {
        leaveStatement(node)
    }

    /// Recursively extract definitions from any pattern type.
    private func extractDefsFromPattern(_ pattern: PatternSyntax) {
        if let identifier = pattern.as(IdentifierPatternSyntax.self) {
            recordDef(VariableID(name: identifier.identifier.text, scopeDepth: scopeDepth))
        } else if let tuple = pattern.as(TuplePatternSyntax.self) {
            for element in tuple.elements {
                extractDefsFromPattern(element.pattern)
            }
        } else if let valueBinding = pattern.as(ValueBindingPatternSyntax.self) {
            extractDefsFromPattern(valueBinding.pattern)
        } else if let expression = pattern.as(ExpressionPatternSyntax.self) {
            extractDefsFromExpression(expression.expression)
        }
        // Wildcards and type patterns bind nothing.
    }

    /// Extract definitions from expression patterns (enum case bindings).
    private func extractDefsFromExpression(_ expr: ExprSyntax) {
        if let functionCall = expr.as(FunctionCallExprSyntax.self) {
            for argument in functionCall.arguments {
                extractDefsFromExpression(argument.expression)
            }
        } else if let declRef = expr.as(DeclReferenceExprSyntax.self) {
            recordDef(VariableID(name: declRef.baseName.text, scopeDepth: scopeDepth))
        }
    }

    // MARK: - Assignment expressions

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)

        // After operator folding, `=` is AssignmentExprSyntax and compound
        // assignments (+=) are BinaryOperatorExprSyntax. Comparisons that
        // merely end in `=` (==, !=, <=, >=) are not assignments.
        let operatorText: String? =
            if node.operator.is(AssignmentExprSyntax.self) {
                "="
            } else if let op = node.operator.as(BinaryOperatorExprSyntax.self) {
                op.operator.text
            } else {
                nil
            }
        let comparisons: Set<String> = ["==", "!=", "<=", ">="]
        guard let operatorText,
            operatorText.hasSuffix("="),
            !comparisons.contains(operatorText)
        else {
            return .visitChildren
        }

        if let declRef = node.leftOperand.as(DeclReferenceExprSyntax.self) {
            let varID = VariableID(name: declRef.baseName.text, scopeDepth: scopeDepth)
            recordDef(varID)
            // Plain assignment doesn't read the LHS; compound assignment
            // (+=) both reads and writes. Walking only the RHS keeps the
            // LHS out of the use set (a full child walk would re-add it).
            if operatorText != "=" {
                recordUse(varID)
            }
            walk(node.rightOperand)
            return .skipChildren
        }

        // Member/subscript writes read their base; the default walk
        // collects the base reference.
        return .visitChildren
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        leaveStatement(node)
    }

    // MARK: - For loop pattern

    override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        extractDefsFromPattern(node.pattern)
        return .visitChildren
    }

    override func visitPost(_ node: ForStmtSyntax) {
        leaveStatement(node)
    }

    // MARK: - Guard/if let bindings

    override func visit(_ node: OptionalBindingConditionSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        // `if let x` and `guard let x` with no `= expression` are shorthand for `= x`: they read the
        // variable they shadow, which the walk below cannot see because no reference is written.
        if node.initializer == nil, let identifier = node.pattern.as(IdentifierPatternSyntax.self) {
            recordUse(VariableID(name: identifier.identifier.text, scopeDepth: scopeDepth))
        }
        extractDefsFromPattern(node.pattern)
        return .visitChildren
    }

    override func visitPost(_ node: OptionalBindingConditionSyntax) {
        leaveStatement(node)
    }

    // MARK: - Closures (conservative)

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        enterStatement(node)
        // Everything a closure references is a potential capture: mark it
        // used to prevent false dead-store positives.
        let captureExtractor = ClosureCaptureExtractor(scopeDepth: scopeDepth + 1)
        captureExtractor.walk(node)
        for variable in captureExtractor.capturedVariables {
            recordUse(variable)
        }
        return .skipChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        leaveStatement(node)
    }
}

// MARK: - ClosureCaptureExtractor

/// Extracts variables referenced inside a closure body (potential captures).
private final class ClosureCaptureExtractor: SyntaxVisitor {
    /// Variables referenced in the closure (potential captures).
    var capturedVariables = Set<VariableID>()

    /// Variables defined inside the closure (not captures).
    var localVariables = Set<String>()

    let scopeDepth: Int

    init(scopeDepth: Int) {
        self.scopeDepth = scopeDepth
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.baseName.text
        if !localVariables.contains(name) {
            // Parent scope depth for potential captures.
            capturedVariables.insert(VariableID(name: name, scopeDepth: scopeDepth - 1))
        }
        return .visitChildren
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let identifier = node.pattern.as(IdentifierPatternSyntax.self) {
            localVariables.insert(identifier.identifier.text)
        }
        return .visitChildren
    }
}

// MARK: - UnmodeledWriteCollector

/// Names written where the CFG cannot place the write: assignments inside
/// closures and nested functions (they run at an unknown time, possibly
/// several times), and `inout` arguments anywhere in the body.
private final class UnmodeledWriteCollector: SyntaxVisitor {
    private var writes: Set<String> = []

    /// Names a method is called on (`x.f()`), and the names declared `var`:
    /// a method called on a `var` may mutate it.
    private var methodReceivers: Set<String> = []
    private var variables: Set<String> = []

    var names: Set<String> { writes.union(methodReceivers.intersection(variables)) }

    /// Depth of closures and nested functions around the current node.
    private var deferredDepth = 0

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        deferredDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        deferredDepth -= 1
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        deferredDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        deferredDepth -= 1
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        if let name = Self.rootName(of: node.expression) {
            writes.insert(name)
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
            let name = Self.rootName(of: base)
        {
            methodReceivers.insert(name)
        }
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.bindingSpecifier.tokenKind == .keyword(.var) else { return .visitChildren }
        for binding in node.bindings {
            if let identifier = binding.pattern.as(IdentifierPatternSyntax.self) {
                variables.insert(identifier.identifier.text)
            }
        }
        return .visitChildren
    }

    override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        guard deferredDepth > 0, Self.isAssignment(node.operator),
            let name = Self.rootName(of: node.leftOperand)
        else { return .visitChildren }
        writes.insert(name)
        return .visitChildren
    }

    /// `=` and the compound assignments (`+=`, `&&=`, ...), not comparisons.
    private static func isAssignment(_ operatorExpression: ExprSyntax) -> Bool {
        if operatorExpression.is(AssignmentExprSyntax.self) {
            return true
        }
        guard let binary = operatorExpression.as(BinaryOperatorExprSyntax.self) else { return false }
        let text = binary.operator.text
        let comparisons: Set<String> = ["==", "!=", "<=", ">=", "===", "!=="]
        return text.hasSuffix("=") && !comparisons.contains(text)
    }

    /// `x`, `x.y` or `x[i]` → `x`.
    private static func rootName(of expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.text
        }
        if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base {
            return rootName(of: base)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            return rootName(of: subscriptCall.calledExpression)
        }
        return nil
    }
}

// MARK: - Local names

/// Finds the names a per-name lattice can trust: declared once in the body,
/// by a plain `let`/`var` binding, and read only inside the declaring scope
/// after the declaration. A name declared twice (shadowing, sibling scopes),
/// bound by a parameter or a pattern, or read where its declaration is not in
/// scope (so the read is of a parameter, a property or a global) is left out.
private final class LocalNameResolver: SyntaxVisitor {
    private var declarations: [String: [IdentifierPatternSyntax]] = [:]
    private var parameters: Set<String> = []
    private var references: [String: [DeclReferenceExprSyntax]] = [:]

    override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
        declarations[node.identifier.text, default: []].append(node)
        return .visitChildren
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        parameters.insert((node.secondName ?? node.firstName).text)
        return .visitChildren
    }

    override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
        parameters.insert((node.secondName ?? node.firstName).text)
        return .visitChildren
    }

    override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind {
        parameters.insert(node.name.text)
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        // `a.x` and `.x` name a member, not the local `x`.
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            return .visitChildren
        }
        references[node.baseName.text, default: []].append(node)
        return .visitChildren
    }

    var trackedNames: Set<String> {
        var tracked: Set<String> = []
        for (name, patterns) in declarations where patterns.count == 1 && !parameters.contains(name) {
            guard let declaration = Self.statement(declaring: patterns[0]),
                let scope = declaration.parent?.as(CodeBlockItemListSyntax.self)
            else { continue }
            let inScope = (references[name] ?? []).allSatisfy { reference in
                reference.position >= declaration.endPosition && Self.isInside(Syntax(reference), scope.id)
            }
            if inScope { tracked.insert(name) }
        }
        return tracked
    }

    /// The statement of `let x = …` or `var x = …` declaring the pattern, or
    /// nil for any other binding form (`if let`, `for x in`, `case let x`).
    private static func statement(declaring pattern: IdentifierPatternSyntax) -> CodeBlockItemSyntax? {
        guard let binding = pattern.parent?.as(PatternBindingSyntax.self),
            let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self)
        else { return nil }
        return declaration.parent?.as(CodeBlockItemSyntax.self)
    }

    private static func isInside(_ node: Syntax, _ ancestor: SyntaxIdentifier) -> Bool {
        var current = node.parent
        while let candidate = current {
            if candidate.id == ancestor { return true }
            current = candidate.parent
        }
        return false
    }
}
