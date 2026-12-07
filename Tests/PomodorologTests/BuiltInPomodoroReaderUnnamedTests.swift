import Foundation
import Testing
@testable import Pomodorolog

// Droppy 17's PomodoroManager: the same fields as 16.0.1 in the same order,
// but built without Swift's reflection names, so `Mirror` hands back every
// field, nested ones too, with no label, and an enum without a raw value
// prints its type instead of its case. The class's ivar list still names its
// stored properties. These fakes give their mirrors no labels by hand.

private enum UnnamedSessionKind: String { case focus, `break` }
/// No raw value, and no case name either.
private enum UnnamedRunMode: CustomStringConvertible {
    case countdown, stopwatch
    var description: String { "Droppy.PomodoroRunMode" }
}
private enum UnnamedProvenance: String { case local, appleClock }

private struct UnnamedSelection: CustomReflectable {
    var sectionID: String
    var minutes: Int
    var customMirror: Mirror {
        let children: [(label: String?, value: Any)] = [(nil, sectionID), (nil, minutes)]
        return Mirror(self, children: children)
    }
}

private struct UnnamedSection: CustomReflectable {
    var id: String
    var name: String
    var colorHex: String
    var timers: [Int]
    var order: Int
    var customMirror: Mirror {
        let children: [(label: String?, value: Any)] = [
            (nil, id), (nil, name), (nil, colorHex), (nil, timers), (nil, order),
        ]
        return Mirror(self, children: children)
    }
}

private final class UnnamedPomodoroManager: CustomReflectable {
    var _isInstalled = true
    var _isEnabled = true
    var _isActive = true
    var _remainingSeconds = 0
    var _sections = [
        UnnamedSection(id: "focus", name: "Focus", colorHex: "#FF9500", timers: [5, 10, 15, 25, 50], order: 0),
        UnnamedSection(id: "break", name: "Break", colorHex: "#0A84FF", timers: [5, 10, 15], order: 1),
    ]
    var _activeSelection: UnnamedSelection? = UnnamedSelection(sectionID: "focus", minutes: 25)
    var _sessionKind = UnnamedSessionKind.focus
    var _focusTitle: String? = "Write the plan"
    var _runMode = UnnamedRunMode.stopwatch
    var _isPaused = true
    var _isOvertime = false
    var _completedSessions = 3
    var _timerProvenance = UnnamedProvenance.local
    var _totalDurationSeconds: Double = 0
    var _nativeTimerID: String?
    var _nativeTimerTitle: String?
    var _nativeTimerDeadline: Date?
    var _selectedSectionID = "focus"
    var _selectedMinutes = 25
    var _timer: Timer?
    var _endTime: Date?
    var _pausedRemainingSeconds: Int?
    var _pausedOvertimeSeconds: Int?
    var _stopwatchStartTime: Date? = Date(timeIntervalSince1970: 1_780_000_000)
    var _stopwatchPausedElapsedSeconds: Int? = 90
    /// Leaves the last field out of the mirror, as a Droppy whose metadata
    /// and ivar list disagree would.
    var dropsLastField = false

    var customMirror: Mirror {
        var children: [(label: String?, value: Any)] = [
            (nil, _isInstalled), (nil, _isEnabled), (nil, _isActive), (nil, _remainingSeconds),
            (nil, _sections), (nil, _activeSelection as Any), (nil, _sessionKind), (nil, _focusTitle as Any),
            (nil, _runMode), (nil, _isPaused), (nil, _isOvertime), (nil, _completedSessions),
            (nil, _timerProvenance), (nil, _totalDurationSeconds), (nil, _nativeTimerID as Any),
            (nil, _nativeTimerTitle as Any), (nil, _nativeTimerDeadline as Any), (nil, _selectedSectionID),
            (nil, _selectedMinutes), (nil, _timer as Any), (nil, _endTime as Any),
            (nil, _pausedRemainingSeconds as Any), (nil, _pausedOvertimeSeconds as Any),
            (nil, _stopwatchStartTime as Any), (nil, _stopwatchPausedElapsedSeconds as Any),
            (nil, dropsLastField),
        ]
        if dropsLastField { children.removeLast() }
        return Mirror(self, children: children, displayStyle: .class)
    }
}

@MainActor
@Suite struct BuiltInPomodoroReaderUnnamedTests {
    @Test func theIvarListNamesTheFieldsInOrder() {
        let names = MirrorFields.storedPropertyNames(of: UnnamedPomodoroManager())
        #expect(names.first == "_isInstalled")
        #expect(names.last == "dropsLastField")
        #expect(names.count == UnnamedPomodoroManager().customMirror.children.count)
    }

    @Test func readsEveryFieldWithoutReflectionNames() throws {
        let reader = BuiltInPomodoroReader()
        let fake = UnnamedPomodoroManager()
        reader.attach(fake)

        let snapshot = try reader.read().get()

        #expect(snapshot.isActive)
        #expect(snapshot.isPaused)
        #expect(!snapshot.isOvertime)
        #expect(snapshot.runMode == "stopwatch")
        #expect(snapshot.sessionKind == "focus")
        #expect(snapshot.provenance == "local")
        #expect(snapshot.activeSelection == .init(sectionID: "focus", minutes: 25))
        #expect(snapshot.completedSessions == 3)
        #expect(snapshot.focusTitle == "Write the plan")
        #expect(snapshot.stopwatchStartTime == Date(timeIntervalSince1970: 1_780_000_000))
        #expect(snapshot.stopwatchPausedElapsedSeconds == 90)
        #expect(snapshot.endTime == nil)
        #expect(snapshot.sections == [
            .init(id: "focus", name: "Focus", colorHex: "#FF9500"),
            .init(id: "break", name: "Break", colorHex: "#0A84FF"),
        ])
    }

    @Test func theFirstCaseReadsByPositionToo() throws {
        let reader = BuiltInPomodoroReader()
        let fake = UnnamedPomodoroManager()
        fake._runMode = .countdown
        fake._activeSelection = nil
        reader.attach(fake)

        let snapshot = try reader.read().get()

        #expect(snapshot.runMode == "countdown")
        #expect(snapshot.activeSelection == nil)
    }

    @Test func fieldsThatCannotBeLinedUpAreNotGuessed() {
        let reader = BuiltInPomodoroReader()
        let fake = UnnamedPomodoroManager()
        fake.dropsLastField = true
        reader.attach(fake)

        guard case .failure(.fields(let problems)) = reader.read() else {
            Issue.record("fields that do not line up with the ivar list were read anyway")
            return
        }
        #expect(problems.count == 1)
        #expect(problems.first?.contains("have no names") == true)
    }

    @Test func aSectionWhoseStringsMovedIsRejected() {
        let reader = BuiltInPomodoroReader()
        let fake = UnnamedPomodoroManager()
        fake._sections = [
            UnnamedSection(id: "focus", name: "#FF9500", colorHex: "Focus", timers: [25], order: 0)
        ]
        reader.attach(fake)

        guard case .failure(.fields(let problems)) = reader.read() else {
            Issue.record("a section with its strings out of place was read anyway")
            return
        }
        #expect(problems == ["_sections[].colorHex is \"Focus\", not a colour"])
    }

    @Test func theInventoryNamesFieldsFromTheIvarList() {
        let reader = BuiltInPomodoroReader()
        let fake = UnnamedPomodoroManager()
        reader.attach(fake)

        let inventory = withExtendedLifetime(fake) { reader.inventory() }

        #expect(inventory.contains("_isActive: Swift.Bool"))
        #expect(inventory.contains("_stopwatchPausedElapsedSeconds: Swift.Optional<Swift.Int>"))
    }
}
