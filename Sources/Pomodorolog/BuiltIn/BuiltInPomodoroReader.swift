//
//  BuiltInPomodoroReader.swift
//  Pomodorolog
//
//  Reads Droppy's `PomodoroManager` into a `BuiltInSnapshot` with Swift's
//  `Mirror`, field by field, by name. Unofficial and read-only: `Mirror`
//  copies the values out without calling any of Droppy's code. The names below
//  are Droppy 16.0.1's (`@Observable` keeps each property in `_name`). A Droppy
//  that renames one makes `read()` fail and say which, and nothing is guessed.
//
//  Droppy 17 ships without Swift's reflection names, so `Mirror` hands back
//  the same fields in the same order with no labels. The class's Objective-C
//  ivar list still names every stored property, in declaration order, so the
//  manager's fields are labelled from it by position. The few nested types
//  (the selection, a section) have no ivar list and are labelled by their
//  Droppy 16.0.1 order, and enums by their case order. Every value is still
//  copied by `Mirror` and type-checked, so a layout that moved fails the
//  read and says why; nothing is read from raw memory.
//

import Foundation
import ObjectiveC

@MainActor
final class BuiltInPomodoroReader {
    enum Failure: Error, Equatable, CustomStringConvertible {
        /// Nothing attached, or the object went away.
        case noObject
        /// Fields that are missing or hold something unexpected.
        case fields([String])

        var description: String {
            switch self {
            case .noObject: "no PomodoroManager attached"
            case .fields(let problems): problems.joined(separator: "; ")
            }
        }
    }

    /// Droppy 16.0.1's declaration order for the nested types, used only when
    /// their fields come without names.
    nonisolated static let selectionFields = ["sectionID", "minutes"]
    nonisolated static let sectionFields = ["id", "name", "colorHex", "timers", "order"]
    /// Case order of Droppy 16.0.1's enums, used only when their case names
    /// are missing.
    nonisolated static let runModeCases = ["countdown", "stopwatch"]
    nonisolated static let sessionKindCases = ["focus", "break"]
    nonisolated static let provenanceCases = ["local", "appleClock"]

    /// Droppy's object. Weak, so the reader never keeps it alive.
    private(set) weak var object: AnyObject?

    func attach(_ object: AnyObject) {
        self.object = object
    }

    /// Every stored field of the object with its type, for the probe log.
    func inventory() -> [String] {
        guard let object else { return [] }
        let names = MirrorFields.storedPropertyNames(of: object)
        let children = Array(Mirror(reflecting: object).children)
        return children.enumerated().map { index, child in
            var label = child.label ?? ""
            if label.isEmpty, names.count == children.count { label = names[index] }
            return "\(label.isEmpty ? "(no label)" : label): \(MirrorFields.typeName(child.value))"
        }
    }

    func read() -> Result<BuiltInSnapshot, Failure> {
        guard let object else { return .failure(.noObject) }
        var fields = MirrorFields(
            Mirror(reflecting: object),
            positionalLabels: MirrorFields.storedPropertyNames(of: object)
        )

        let snapshot = BuiltInSnapshot(
            isActive: fields.value("_isActive", false),
            isPaused: fields.value("_isPaused", false),
            isOvertime: fields.value("_isOvertime", false),
            runMode: fields.caseName("_runMode", cases: Self.runModeCases),
            sessionKind: fields.caseName("_sessionKind", cases: Self.sessionKindCases),
            provenance: fields.caseName("_timerProvenance", cases: Self.provenanceCases),
            activeSelection: fields.record("_activeSelection", positionalLabels: Self.selectionFields) { selection in
                BuiltInSnapshot.Selection(
                    sectionID: selection.value("sectionID", ""),
                    minutes: selection.value("minutes", 0)
                )
            },
            selectedSectionID: fields.value("_selectedSectionID", ""),
            selectedMinutes: fields.value("_selectedMinutes", 0),
            remainingSeconds: fields.value("_remainingSeconds", 0),
            totalDurationSeconds: fields.value("_totalDurationSeconds", 0),
            endTime: fields.optional("_endTime", as: Date.self),
            pausedRemainingSeconds: fields.optional("_pausedRemainingSeconds", as: Int.self),
            pausedOvertimeSeconds: fields.optional("_pausedOvertimeSeconds", as: Int.self),
            stopwatchStartTime: fields.optional("_stopwatchStartTime", as: Date.self),
            stopwatchPausedElapsedSeconds: fields.optional("_stopwatchPausedElapsedSeconds", as: Int.self),
            completedSessions: fields.value("_completedSessions", 0),
            focusTitle: fields.optional("_focusTitle", as: String.self),
            nativeTimerID: fields.optional("_nativeTimerID", as: String.self),
            nativeTimerTitle: fields.optional("_nativeTimerTitle", as: String.self),
            nativeTimerDeadline: fields.optional("_nativeTimerDeadline", as: Date.self),
            sections: fields.records("_sections", positionalLabels: Self.sectionFields) { section in
                let colorHex: String = section.value("colorHex", "")
                // Three of a section's fields are strings, so a moved field
                // would still pass the type check. A colour that is not one
                // catches it.
                if !colorHex.isEmpty, !colorHex.hasPrefix("#") {
                    section.reject("colorHex", "is \"\(colorHex)\", not a colour")
                }
                return BuiltInSnapshot.Section(
                    id: section.value("id", ""),
                    name: section.value("name", ""),
                    colorHex: colorHex
                )
            }
        )
        return fields.problems.isEmpty ? .success(snapshot) : .failure(.fields(fields.problems))
    }
}

/// The children of a `Mirror` by label. Every read that fails adds a line to
/// `problems` and returns a placeholder, so one pass reports everything.
struct MirrorFields {
    private let values: [String: Any]
    private let path: String
    /// Set when the fields could not be named at all, so each read does not
    /// add a "missing" line of its own.
    private let isUnnamed: Bool
    private(set) var problems: [String] = []

    /// `positionalLabels` names the children by position when the mirror
    /// gives them no labels, as Droppy 17 does. It is only used when the
    /// counts agree; otherwise the fields are reported as unreadable.
    init(_ mirror: Mirror, path: String = "", positionalLabels: [String]? = nil) {
        let children = Array(mirror.children)
        let hasLabels = children.contains { !($0.label ?? "").isEmpty }
        var values: [String: Any] = [:]
        var problems: [String] = []
        var isUnnamed = false
        if hasLabels || children.isEmpty {
            for child in children {
                if let label = child.label, !label.isEmpty { values[label] = child.value }
            }
        } else if let names = positionalLabels, names.count == children.count {
            for (name, child) in zip(names, children) where !name.isEmpty {
                values[name] = child.value
            }
        } else {
            isUnnamed = true
            let expected = positionalLabels.map { " and Pomolog knows \($0.count) names for them" } ?? ""
            problems.append("\(path.isEmpty ? "the fields" : String(path.dropLast())) have no names: \(children.count) fields\(expected)")
        }
        self.values = values
        self.path = path
        self.isUnnamed = isUnnamed
        self.problems = problems
    }

    /// A field that always holds a value of type `T`.
    mutating func value<T>(_ label: String, _ placeholder: T) -> T {
        guard let raw = raw(label) else { return placeholder }
        guard let value = raw as? T else {
            problems.append("\(path)\(label) is \(Self.typeName(raw)), not \(T.self)")
            return placeholder
        }
        return value
    }

    /// An optional field: nil when it is empty.
    mutating func optional<T>(_ label: String, as type: T.Type) -> T? {
        guard let raw = raw(label), let inner = Self.unwrapped(raw) else { return nil }
        guard let value = inner as? T else {
            problems.append("\(path)\(label) is \(Self.typeName(raw)), not \(T.self)?")
            return nil
        }
        return value
    }

    /// An enum field, as its raw value when that is a string, otherwise as
    /// its case name. When the binary carries no case names, a case without
    /// a payload is named by its position in `cases`.
    mutating func caseName(_ label: String, cases: [String] = []) -> String {
        guard let raw = raw(label) else { return "" }
        guard Mirror(reflecting: raw).displayStyle == .enum else {
            problems.append("\(path)\(label) is \(Self.typeName(raw)), not an enum")
            return ""
        }
        if let representable = raw as? any RawRepresentable, let text = representable.rawValue as? String {
            return text
        }
        let described = String(describing: raw)
        if Self.isIdentifier(described), described != String(describing: type(of: raw)) {
            return described
        }
        if let index = Self.caseIndex(raw), cases.indices.contains(index) {
            return cases[index]
        }
        problems.append("\(path)\(label) is \(Self.typeName(raw)) with no case name Pomolog can read")
        return ""
    }

    /// A struct field, or an optional one (nil when empty), read by `build`.
    mutating func record<T>(
        _ label: String,
        positionalLabels: [String]? = nil,
        _ build: (inout MirrorFields) -> T
    ) -> T? {
        guard let raw = raw(label), let inner = Self.unwrapped(raw) else { return nil }
        var nested = MirrorFields(Mirror(reflecting: inner), path: "\(path)\(label).", positionalLabels: positionalLabels)
        let result = build(&nested)
        problems += nested.problems
        return result
    }

    /// An array field, each element read by `build`.
    mutating func records<T>(
        _ label: String,
        positionalLabels: [String]? = nil,
        _ build: (inout MirrorFields) -> T
    ) -> [T] {
        guard let raw = raw(label) else { return [] }
        let mirror = Mirror(reflecting: raw)
        guard mirror.displayStyle == .collection else {
            problems.append("\(path)\(label) is \(Self.typeName(raw)), not an array")
            return []
        }
        var results: [T] = []
        for child in mirror.children {
            var nested = MirrorFields(Mirror(reflecting: child.value), path: "\(path)\(label)[].", positionalLabels: positionalLabels)
            results.append(build(&nested))
            problems += nested.problems
        }
        return results
    }

    /// Records a value that has the right type but cannot be right.
    mutating func reject(_ label: String, _ reason: String) {
        problems.append("\(path)\(label) \(reason)")
    }

    private mutating func raw(_ label: String) -> Any? {
        guard let raw = values[label] else {
            if !isUnnamed { problems.append("\(path)\(label) is missing") }
            return nil
        }
        return raw
    }

    /// The names of a class's own stored properties, in declaration order,
    /// from its Objective-C ivar list. Empty when there is none.
    static func storedPropertyNames(of object: AnyObject) -> [String] {
        var count: UInt32 = 0
        guard let list = class_copyIvarList(type(of: object), &count) else { return [] }
        defer { free(list) }
        return (0..<Int(count)).map { index in
            ivar_getName(list[index]).map { String(cString: $0) } ?? ""
        }
    }

    /// The case number of an enum without payloads, which Swift stores in a
    /// single byte in declaration order. Nil for anything larger.
    static func caseIndex(_ value: Any) -> Int? {
        func index<T>(_ value: T) -> Int? {
            guard MemoryLayout<T>.size == 1 else { return nil }
            return withUnsafeBytes(of: value) { Int($0[0]) }
        }
        return _openExistential(value, do: index)
    }

    /// Whether `text` is a bare Swift name, as a case name prints. Without
    /// reflection names an enum prints its type instead.
    static func isIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first == "_" || CharacterSet.letters.contains(first) else {
            return false
        }
        return text.unicodeScalars.allSatisfy { $0 == "_" || CharacterSet.alphanumerics.contains($0) }
    }

    /// The value inside an optional, nil when it is empty; any other value
    /// as it is.
    static func unwrapped(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .optional else { return value }
        return mirror.children.first?.value
    }

    static func typeName(_ value: Any) -> String {
        String(reflecting: type(of: value))
    }
}
