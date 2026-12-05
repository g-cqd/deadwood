//  HierarchyDifferentialTests.swift
//  deadwood
//
//  Class hierarchy analysis (Dean, Grove & Chambers 1995) on protocols: a call through a
//  protocol requirement may reach the member of that name in every type that conforms to the
//  protocol, directly, through a refined protocol, a superclass or an extension. Random
//  hierarchies are checked against a closure the test computes from its own model of them.

import Foundation
import SymbolFacts
import Testing

@testable import DeadwoodCore

/// A random program: protocols refining earlier protocols, classes inheriting from earlier
/// classes, structs; each type conforms to some protocols, some of them added by an extension,
/// and has a member for every requirement it must witness plus members no protocol requires.
private struct Hierarchy {
    enum Kind { case `protocol`, `class`, `struct` }

    struct TypeDecl {
        let name: String
        let kind: Kind
        /// The superclass first, then protocols, as written on the declaration.
        var inherits: [String]
        /// Conformances an extension adds.
        var extensionConformances: [String]
        /// Requirements a protocol declares, or members a type declares in its body.
        var members: [String]
        /// Members a type declares in its extension.
        var extensionMembers: [String]
    }

    var types: [TypeDecl] = []
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        let protocolCount = 2 + next(5)
        let classCount = 1 + next(4)
        let structCount = 1 + next(4)
        var requirementCount = 0
        for index in 0..<protocolCount {
            let refines = (0..<index).filter { _ in next(3) == 0 }.map { "P\($0)" }
            let requirements = (0..<(1 + next(2))).map { _ in
                requirementCount += 1
                return "r\(requirementCount - 1)"
            }
            types.append(
                TypeDecl(
                    name: "P\(index)",
                    kind: .protocol,
                    inherits: refines,
                    extensionConformances: [],
                    members: requirements,
                    extensionMembers: []
                )
            )
        }
        let protocols = types.map(\.name)
        let names = (0..<requirementCount).map { "r\($0)" } + ["u0", "u1", "u2"]
        for index in 0..<(classCount + structCount) {
            let isClass = index < classCount
            var inherits: [String] = []
            if isClass, index > 0, next(2) == 0 { inherits.append("C\(next(index))") }
            inherits += protocols.filter { _ in next(4) == 0 }
            let added = protocols.filter { !inherits.contains($0) && next(6) == 0 }
            types.append(
                TypeDecl(
                    name: isClass ? "C\(index)" : "S\(index - classCount)",
                    kind: isClass ? .class : .struct,
                    inherits: inherits,
                    extensionConformances: added,
                    members: [],
                    extensionMembers: []
                )
            )
            // Every requirement it must witness, and names no protocol of it requires, once along
            // its superclass chain (a subclass may not redeclare without `override`).
            let position = types.count - 1
            let inherited = superclassMembers(of: types[position])
            for name in names where !inherited.contains(name) {
                let required = requirements(of: types[position]).contains(name)
                guard required || next(4) == 0 else { continue }
                if next(3) == 0 {
                    types[position].extensionMembers.append(name)
                } else {
                    types[position].members.append(name)
                }
            }
        }
    }

    private mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }

    func type(named name: String) -> TypeDecl? { types.first { $0.name == name } }

    /// What a type conforms to or inherits from: what it names, and what those name, transitively.
    func closure(of name: String) -> Set<String> {
        var reached: Set<String> = []
        var stack = [name]
        while let current = stack.popLast() {
            guard let type = type(named: current) else { continue }
            for parent in type.inherits + type.extensionConformances where reached.insert(parent).inserted {
                stack.append(parent)
            }
        }
        return reached
    }

    /// The requirements of every protocol the type conforms to.
    func requirements(of type: TypeDecl) -> Set<String> {
        var required: Set<String> = []
        for name in closure(of: type.name) {
            if let parent = self.type(named: name), parent.kind == .protocol { required.formUnion(parent.members) }
        }
        return required
    }

    private func superclassMembers(of type: TypeDecl) -> Set<String> {
        var members: Set<String> = []
        var current = type.inherits.first.flatMap { self.type(named: $0) }
        while let superclass = current, superclass.kind == .class {
            members.formUnion(superclass.members + superclass.extensionMembers)
            current = superclass.inherits.first.flatMap { self.type(named: $0) }
        }
        return members
    }

    /// The program, with the line of each type member: `fileprivate` everywhere, so that only
    /// `main` is a root, and `main` names every type and protocol but no member.
    func source() -> (text: String, memberLines: [Int: (type: String, member: String)]) {
        var lines: [String] = []
        var memberLines: [Int: (type: String, member: String)] = [:]
        func clause(_ names: [String]) -> String { names.isEmpty ? "" : ": " + names.joined(separator: ", ") }
        for type in types {
            switch type.kind {
            case .protocol:
                lines.append("fileprivate protocol \(type.name)\(clause(type.inherits)) {")
                for requirement in type.members { lines.append("    func \(requirement)()") }
            case .class, .struct:
                lines.append(
                    "fileprivate \(type.kind == .class ? "class" : "struct") \(type.name)\(clause(type.inherits)) {"
                )
                for member in type.members {
                    lines.append("    fileprivate func \(member)() {}")
                    memberLines[lines.count] = (type.name, member)
                }
            }
            lines.append("}")
            if !type.extensionConformances.isEmpty || !type.extensionMembers.isEmpty {
                lines.append("extension \(type.name)\(clause(type.extensionConformances)) {")
                for member in type.extensionMembers {
                    lines.append("    fileprivate func \(member)() {}")
                    memberLines[lines.count] = (type.name, member)
                }
                lines.append("}")
            }
        }
        lines.append("@main")
        lines.append("struct Main {")
        lines.append("    static func main() {")
        for type in types {
            lines.append(
                type.kind == .protocol ? "        let _: [any \(type.name)] = []" : "        _ = \(type.name).self"
            )
        }
        lines.append("    }")
        lines.append("}")
        return (lines.joined(separator: "\n") + "\n", memberLines)
    }
}

@Suite("Class hierarchy analysis against a model of the hierarchy")
struct HierarchyDifferentialTests {
    @Test("A type's conformances are its declared ones, through refinements, superclasses and extensions")
    func conformanceClosureMatchesTheModel() {
        var mismatches = 0
        for seed in 0..<300 {
            let hierarchy = Hierarchy(seed: UInt64(seed))
            let context = CorpusContext(result: makeFacts(hierarchy.source().text))
            for type in hierarchy.types {
                let want = hierarchy.closure(of: type.name)
                let got = context.allConformances(ofTypeNamed: type.name)
                guard got != want else { continue }
                mismatches += 1
                if mismatches <= 3 {
                    Issue.record("seed \(seed): \(type.name) conforms to \(got.sorted()), not \(want.sorted())")
                }
            }
        }
        #expect(mismatches == 0)
    }

    @Test("Through a used protocol, the members witnessing its requirements stay alive and only those")
    func witnessesAreExactlyTheConformingMembers() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deadwood-cha-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var mismatches = 0
        var witnesses = 0
        var unrequired = 0
        for seed in 0..<150 {
            let hierarchy = Hierarchy(seed: UInt64(seed))
            let (source, memberLines) = hierarchy.source()
            let file = directory.appendingPathComponent("Seed\(seed).swift")
            try source.write(to: file, atomically: true, encoding: .utf8)
            let report = await Analyzer().analyze(files: [file.path])
            let reported = Set(report.findings.filter { $0.rule == .unusedFunction }.map(\.line))
            for (line, member) in memberLines {
                guard let type = hierarchy.type(named: member.type) else { continue }
                let required = hierarchy.requirements(of: type).contains(member.member)
                if required { witnesses += 1 } else { unrequired += 1 }
                guard reported.contains(line) == required else { continue }
                mismatches += 1
                if mismatches <= 3 {
                    let verdict = required ? "reported, but it witnesses" : "kept, but no protocol of it requires"
                    Issue.record("seed \(seed): \(member.type).\(member.member) \(verdict) it\n\(source)")
                }
            }
        }
        #expect(mismatches == 0)
        #expect(witnesses > 300 && unrequired > 100, "witnesses \(witnesses), unrequired \(unrequired)")
    }

    @Test("A conforming type nothing names is reported with its witnesses, though its protocol is used")
    func unnamedConformingTypeIsReported() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deadwood-rta-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Shapes.swift")
        try """
        fileprivate protocol Shape { func area() -> Int }
        fileprivate struct Square: Shape { func area() -> Int { 4 } }
        fileprivate struct Circle: Shape { func area() -> Int { 3 } }
        @main
        struct Main {
            static func main() {
                let shapes: [any Shape] = [Square()]
                print(shapes.map { $0.area() })
            }
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        let report = await Analyzer().analyze(files: [file.path])
        let reported = report.findings.map { "\($0.rule.rawValue):\($0.line)" }
        #expect(reported == ["unused-type:3"])
    }
}
