import Foundation
import ScadrettoCore
import TreeSitter
import TreeSitterOpenscad

public enum SyntaxKind: Sendable {
    case comment, string, number, keyword, identifier, error
    /// The name a module or function call invokes, when OpenSCAD itself defines it.
    case builtinCall
    /// The name a module or function call invokes, when the program or a library defines it.
    case call
    /// The name a module or function declaration introduces.
    case declaration
    /// A special variable such as `$fn`.
    case specialVariable
    /// A statement modifier: `!` root, `#` highlight, `%` background or `*` disable.
    case modifier
}

public struct SyntaxRange: Sendable {
    public let range: Range<Int>
    public let kind: SyntaxKind
}

public struct SyntaxCall: Sendable {
    /// Byte range of the callee identifier.
    public let name: Range<Int>
    /// Byte range of the call (name and argument list), matching the span
    /// the worker reports for an executed module instance.
    public let call: Range<Int>
    /// Byte range of the statement this call heads: the transform chain from
    /// its first modifier through its tail (`;`, block or nested statement).
    public let statement: Range<Int>
    /// Byte range of the statement's terminating `;` when the tail is a lone
    /// semicolon. Nil when the tail is a block, a nested statement or a
    /// missing or erroneous token: the cases a prefix anchor must reject.
    public let terminator: Range<Int>?
    /// The statement's modifier bytes in source order: `!` root, `#`
    /// highlight, `%` background and `*` disable.
    public let modifiers: Data
}

public struct SyntaxSnapshot: Sendable {
    public let documentID: UUID
    public let revision: UInt64
    public let ranges: [SyntaxRange]
    public let calls: [SyntaxCall]
    /// Exact byte span of every expression node in the parsed tree, in source
    /// order. Identifiers and special variables appear only in expression
    /// position, never as a module, assignment or parameter name or a
    /// `dot_index` member. Collected during the single parse walk so an edit
    /// planner can verify worker expression spans without a second tree.
    public let expressions: [Range<Int>]
    /// The name of every module declaration, at any depth.
    public let moduleNames: [Range<Int>]
}

public enum SyntaxError: Error, Sendable {
    case unavailable
    case sourceTooLarge
    case parseFailed
}

// A Tree-sitter pointer never escapes its actor. The wrapper owns destruction
// because Swift actor deinitialization itself is nonisolated.
private final class ParserHandle {
    let pointer: OpaquePointer

    init?() {
        guard let pointer = ts_parser_new() else { return nil }
        guard ts_parser_set_language(pointer, tree_sitter_openscad()) else {
            ts_parser_delete(pointer)
            return nil
        }
        self.pointer = pointer
    }

    deinit {
        ts_parser_delete(pointer)
    }
}

public actor SyntaxParser {
    private let parser = ParserHandle()
    private var lastBytes: Data?
    /// Kept so the next parse can reuse unchanged subtrees. The source bytes
    /// stay alive in `lastBytes`, which tree-sitter requires of the caller.
    /// An owning handle: replacing or clearing it deletes the native tree, so
    /// a parse that fails or cannot reuse it cannot leak or leave it edited.
    private var lastTree: TreeHandle?
    /// BOM length of the cached tree's parsed content. A changed BOM shifts the
    /// content handed to tree-sitter, so reuse is limited to equal starts.
    private var lastParsedStart = 0
    private var lastRanges: [SyntaxRange] = []
    private var lastCalls: [SyntaxCall] = []
    private var lastExpressions: [Range<Int>] = []
    private var lastModuleNames: [Range<Int>] = []

    public init() {}

    public func parse(_ source: SourceSnapshot) throws -> SyntaxSnapshot {
        try Task.checkCancellation()
        let raw = source.buffer.bytes
        if raw != lastBytes {
            guard let parser else { throw SyntaxError.unavailable }
            let start = source.buffer.bomLength
            let length = raw.count - start
            guard length <= UInt32.max else { throw SyntaxError.sourceTooLarge }
            let previous: OpaquePointer?
            if let cached = lastTree?.pointer, let oldBytes = lastBytes, lastParsedStart == start {
                previous = cached
                // The cached tree still describes the old content, so it must be
                // edited to the new bytes before tree-sitter can reuse it.
                var edit = Self.inputEdit(oldContent: oldBytes.subdata(in: start..<oldBytes.count),
                                          newContent: raw.subdata(in: start..<raw.count))
                withUnsafeMutablePointer(to: &edit) { ts_tree_edit(cached, $0) }
            } else {
                // The cached tree cannot be reused (for example the BOM length
                // changed). Release it here instead of leaking it when the new
                // tree replaces the reference below.
                lastTree = nil
                previous = nil
            }
            let tree = raw.withUnsafeBytes { bytes in
                if let base = bytes.bindMemory(to: CChar.self).baseAddress {
                    return ts_parser_parse_string(parser.pointer, previous, base + start, UInt32(length))
                }
                return "".withCString { ts_parser_parse_string(parser.pointer, previous, $0, 0) }
            }
            guard let tree else {
                // The cached tree has just been edited and did not yield a
                // result; drop it so a later parse cannot build on it.
                lastTree = nil
                throw SyntaxError.parseFailed
            }
            let records: (ranges: [SyntaxRange], calls: [SyntaxCall], expressions: [Range<Int>],
                           moduleNames: [Range<Int>])
            do {
                records = try Self.collect(ts_tree_root_node(tree), source: raw, bomLength: start)
            } catch {
                // A cancelled walk leaves no usable tree behind; the next parse starts clean.
                ts_tree_delete(tree)
                lastTree = nil
                lastBytes = nil
                throw error
            }
            // Collect copied every range into fresh arrays, so replacing the
            // cache releases the retiring tree immediately.
            lastTree = TreeHandle(tree)
            lastBytes = raw
            lastParsedStart = start
            lastRanges = records.ranges
            lastCalls = records.calls
            lastExpressions = records.expressions
            lastModuleNames = records.moduleNames
        }
        return SyntaxSnapshot(documentID: source.documentID, revision: source.revision,
                              ranges: lastRanges, calls: lastCalls, expressions: lastExpressions,
                              moduleNames: lastModuleNames)
    }

    /// The minimal edit between two versions of the same parsed content: the
    /// common prefix, the replaced middle, and the common suffix. Tree-sitter
    /// needs this before it will reuse a cached tree for new bytes.
    private static func inputEdit(oldContent: Data, newContent: Data) -> TSInputEdit {
        let oldBytes = Array(oldContent)
        let newBytes = Array(newContent)
        var prefix = 0
        while prefix < oldBytes.count, prefix < newBytes.count, oldBytes[prefix] == newBytes[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldBytes.count - prefix, suffix < newBytes.count - prefix,
              oldBytes[oldBytes.count - 1 - suffix] == newBytes[newBytes.count - 1 - suffix] {
            suffix += 1
        }
        return TSInputEdit(
            start_byte: UInt32(prefix),
            old_end_byte: UInt32(oldBytes.count - suffix),
            new_end_byte: UInt32(newBytes.count - suffix),
            start_point: point(of: prefix, in: oldBytes),
            old_end_point: point(of: oldBytes.count - suffix, in: oldBytes),
            new_end_point: point(of: newBytes.count - suffix, in: newBytes))
    }

    /// Row and byte column of a byte offset, counting `\n` as the line break.
    private static func point(of byte: Int, in bytes: [UInt8]) -> TSPoint {
        var row = 0
        var column = 0
        for index in 0..<byte {
            if bytes[index] == 0x0A { row += 1; column = 0 } else { column += 1 }
        }
        return TSPoint(row: UInt32(row), column: UInt32(column))
    }

    private final class TreeHandle {
        let pointer: OpaquePointer

        init(_ pointer: OpaquePointer) {
            self.pointer = pointer
        }

        deinit {
            ts_tree_delete(pointer)
        }
    }

    private static func collect(_ root: TSNode, source: Data, bomLength: Int) throws
        -> (ranges: [SyntaxRange], calls: [SyntaxCall], expressions: [Range<Int>], moduleNames: [Range<Int>]) {
        var ranges: [SyntaxRange] = []
        var calls: [SyntaxCall] = []
        var expressions: [Range<Int>] = []
        var moduleNames: [Range<Int>] = []
        // A call or declaration names its identifier before the walk reaches it, keyed by the
        // identifier's start byte, so the identifier takes that role instead of a plain one.
        var names: [Int: SyntaxKind] = [:]
        var stack = [root]
        while let node = stack.popLast() {
            try Task.checkCancellation()
            let span = byteRange(node, adding: bomLength)
            if ts_node_is_error(node) || ts_node_is_missing(node) {
                ranges.append(SyntaxRange(range: span, kind: .error))
                continue
            }
            let type = String(cString: ts_node_type(node))
            if expressionTypes.contains(type) || isVariableExpression(node, type: type) {
                expressions.append(span)
            }
            if let kind = (type == "identifier" ? names[span.lowerBound] : nil) ?? classification(type) {
                // The grammar includes the CR in a line comment before LF.
                // A range ending inside CRLF has no display offset.
                var range = span
                if type == "line_comment", !span.isEmpty, span.upperBound < source.count,
                   source[span.upperBound - 1] == 0x0D, source[span.upperBound] == 0x0A {
                    range = span.lowerBound..<(span.upperBound - 1)
                }
                ranges.append(SyntaxRange(range: range, kind: kind))
                continue
            }
            if let named = nameRole(of: node, type: type, source: source, bomLength: bomLength) {
                names[named.start] = named.kind
            }
            if type == "module_call", let call = moduleCall(node, callSpan: span, bomLength: bomLength) {
                calls.append(call)
            }
            if type == "module_item" {
                let name = ts_node_child_by_field_name(node, "name", 4)
                if !ts_node_is_null(name) { moduleNames.append(byteRange(name, adding: bomLength)) }
            }
            for child in (0..<ts_node_child_count(node)).reversed() {
                stack.append(ts_node_child(node, child))
            }
        }
        return (ranges, calls, expressions, moduleNames)
    }

    // Every module_call heads exactly one transform_chain: modifiers and
    // comments before it, one statement tail after. Record that context so
    // prefix insertion can verify the boundary without a second tree.
    private static func moduleCall(_ node: TSNode, callSpan: Range<Int>, bomLength: Int) -> SyntaxCall? {
        let nameNode = ts_node_child_by_field_name(node, "name", 4)
        guard !ts_node_is_null(nameNode) else { return nil }

        var statement = callSpan
        var terminator: Range<Int>?
        var modifiers = Data()
        let chain = ts_node_parent(node)
        if !ts_node_is_null(chain), String(cString: ts_node_type(chain)) == "transform_chain" {
            statement = byteRange(chain, adding: bomLength)
            var sawCall = false
            for index in 0..<ts_node_child_count(chain) {
                let child = ts_node_child(chain, index)
                if ts_node_eq(child, node) {
                    sawCall = true
                    continue
                }
                let childType = String(cString: ts_node_type(child))
                if sawCall {
                    // The first non-comment child after the call is its tail.
                    guard childType != "line_comment", childType != "block_comment" else { continue }
                    if childType == ";", !ts_node_is_error(child), !ts_node_is_missing(child) {
                        terminator = byteRange(child, adding: bomLength)
                    }
                    break
                }
                if childType == "modifier", let byte = modifierByte(child) {
                    modifiers.append(byte)
                }
            }
        }
        return SyntaxCall(name: byteRange(nameNode, adding: bomLength), call: callSpan,
                          statement: statement, terminator: terminator, modifiers: modifiers)
    }

    // A modifier node wraps one anonymous `!`, `#`, `%` or `*` token. Return
    // the token's byte; a malformed token leaves the modifier unverified.
    private static func modifierByte(_ modifier: TSNode) -> UInt8? {
        guard ts_node_child_count(modifier) == 1 else { return nil }
        let token = ts_node_child(modifier, 0)
        guard !ts_node_is_error(token), !ts_node_is_missing(token),
              ts_node_start_byte(token) + 1 == ts_node_end_byte(token) else { return nil }
        let byte = ts_node_type(token)[0]
        return byte == 0 ? nil : UInt8(bitPattern: byte)
    }

    // `identifier` and `special_variable` double as declaration names
    // (module, assignment, parameter, dot-index member) and as expression
    // variables. Only expression positions may be wrapped by an offset.
    private static func isVariableExpression(_ node: TSNode, type: String) -> Bool {
        guard type == "identifier" || type == "special_variable" else { return false }
        let parent = ts_node_parent(node)
        guard !ts_node_is_null(parent) else { return false }
        switch String(cString: ts_node_type(parent)) {
        case "parameter", "special_variable":
            return false
        case "assignment", "module_call", "module_item", "function_item":
            return !ts_node_eq(node, ts_node_child_by_field_name(parent, "name", 4))
        case "dot_index_expression":
            return !ts_node_eq(node, ts_node_child_by_field_name(parent, "index", 5))
        default:
            return true
        }
    }

    // Concrete members of the grammar's expression supertype. Identifiers and
    // special variables join through isVariableExpression; every other
    // expression member appears only in expression position.
    private static let expressionTypes: Set<String> = [
        "assert_expression", "binary_expression", "boolean", "dot_index_expression",
        "echo_expression", "float", "function_call", "function_lit",
        "index_expression", "integer", "let_expression", "list",
        "parenthesized_expression", "range", "string", "ternary_expression",
        "unary_expression", "undef",
    ]

    /// The role of the identifier a call or declaration names, if `node` is one.
    private static func nameRole(of node: TSNode, type: String, source: Data, bomLength: Int)
        -> (start: Int, kind: SyntaxKind)? {
        let builtins: Set<String>
        switch type {
        case "module_call": builtins = builtinModules
        case "function_call": builtins = builtinFunctions
        case "module_item", "function_item": builtins = []
        default: return nil
        }
        let name = ts_node_child_by_field_name(node, "name", 4)
        guard !ts_node_is_null(name), String(cString: ts_node_type(name)) == "identifier" else { return nil }
        let range = byteRange(name, adding: bomLength)
        guard range.upperBound <= source.count else { return nil }
        if type == "module_item" || type == "function_item" { return (range.lowerBound, .declaration) }
        let text = String(decoding: source.subdata(in: range), as: UTF8.self)
        return (range.lowerBound, builtins.contains(text) ? .builtinCall : .call)
    }

    /// Module names OpenSCAD itself provides, including experimental ones such as `roof`.
    private static let builtinModules: Set<String> = [
        "assert", "children", "circle", "color", "cube", "cylinder", "difference", "echo", "fill", "hull",
        "import", "intersection", "linear_extrude", "minkowski", "mirror", "multmatrix", "offset",
        "parent_module", "polygon", "polyhedron", "projection", "render", "resize", "roof", "rotate",
        "rotate_extrude", "scale", "sphere", "square", "surface", "text", "translate", "union",
    ]

    /// Function names OpenSCAD itself provides, including experimental ones such as `object`.
    private static let builtinFunctions: Set<String> = [
        "abs", "acos", "asin", "atan", "atan2", "ceil", "chr", "concat", "cos", "cross", "exp", "floor",
        "fontmetrics", "import", "is_bool", "is_function", "is_list", "is_num", "is_object", "is_string",
        "is_undef", "len", "ln", "log", "lookup", "max", "min", "norm", "object", "ord", "parent_module",
        "pow", "rands", "round", "search", "sign", "sin", "sqrt", "str", "tan", "textmetrics", "version",
        "version_num",
    ]

    private static func byteRange(_ node: TSNode, adding shift: Int) -> Range<Int> {
        (Int(ts_node_start_byte(node)) + shift)..<(Int(ts_node_end_byte(node)) + shift)
    }

    private static func classification(_ type: String) -> SyntaxKind? {
        switch type {
        case "line_comment", "block_comment": .comment
        case "string", "include_path": .string
        case "integer", "float": .number
        case "identifier": .identifier
        case "special_variable": .specialVariable
        case "modifier": .modifier
        case "include", "use", "module", "function", "let", "each", "assert",
             "if", "else", "for", "intersection_for", "true", "false", "undef", "boolean": .keyword
        default: nil
        }
    }
}
