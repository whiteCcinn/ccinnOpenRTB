import Foundation
import Observation
import RTBKit

/// What is open in the timeline, and its filter. The newest play is open, the others closed, until the user says otherwise.
@MainActor
@Observable
final class TimelineViewModel {
    private struct GroupKey: Hashable {
        var playID: Int
        var group: ExpectedList.Group
    }

    private struct ItemKey: Hashable {
        var playID: Int
        var subject: ExpectedEvent.Subject
    }

    var filter = TimelineFilter()
    private(set) var openRows: Set<Int> = []
    /// What the user chose, by play.
    private var chosenPlays: [Int: Bool] = [:]
    private var toggledGroups: Set<GroupKey> = []
    private var openItems: Set<ItemKey> = []

    func isOpen(row id: Int) -> Bool { openRows.contains(id) }

    func toggle(row id: Int) { openRows.formSymmetricDifference([id]) }

    /// A filtered timeline shows what it found.
    func isOpen(play id: Int, isNewest: Bool) -> Bool { chosenPlays[id] ?? (isNewest || filter.isActive) }

    func toggle(play id: Int, isNewest: Bool) { chosenPlays[id] = !isOpen(play: id, isNewest: isNewest) }

    func isOpen(_ group: ExpectedList.Group, in playID: Int) -> Bool {
        (group == .notYet) != toggledGroups.contains(GroupKey(playID: playID, group: group))
    }

    func toggle(_ group: ExpectedList.Group, in playID: Int) { toggledGroups.formSymmetricDifference([GroupKey(playID: playID, group: group)]) }

    func isOpen(_ subject: ExpectedEvent.Subject, in playID: Int) -> Bool { openItems.contains(ItemKey(playID: playID, subject: subject)) }

    func toggle(_ subject: ExpectedEvent.Subject, in playID: Int) { openItems.formSymmetricDifference([ItemKey(playID: playID, subject: subject)]) }
}
