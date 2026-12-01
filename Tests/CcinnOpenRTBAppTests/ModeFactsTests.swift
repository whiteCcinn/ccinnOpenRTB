import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

/// Settings ▸ Modes says what the network gate does.
@Suite("Settings: modes")
struct ModeFactsTests {
    private func sends(_ category: TrackerCategory, in mode: SessionMode, isScript: Bool = false) -> Bool {
        let action = DispatchPolicy.action(for: category, isScript: isScript, mode: mode == .real ? .real : .simulated, offline: mode == .offline)
        if case .record = action { return false }
        return true
    }

    /// Every row the gate decides, in every mode.
    @Test func theTableIsTheGates() {
        for fact in ModeFact.all {
            for category in fact.categories {
                for mode in SessionMode.allCases {
                    #expect(fact.outcome(in: mode).leavesTheMac == sends(category, in: mode), "\(fact.title): \(category) in \(mode)")
                }
            }
        }
        // Every tracker of the gate is in the first row.
        let trackers = TrackerCategory.allCases.filter(\.isTracker)
        #expect(Set(ModeFact.all.first?.categories ?? []) == Set(trackers), "\(trackers)")
    }

    @Test func scriptsRunInRealModeOnly() throws {
        let scripts = try #require(ModeFact.all.first { $0.title == "Tracker scripts" })
        for mode in SessionMode.allCases {
            for category in [TrackerCategory.impression, .verification] {
                #expect(scripts.outcome(in: mode).leavesTheMac == sends(category, in: mode, isScript: true), "\(category) in \(mode)")
            }
        }
    }

    @Test func aClicksPageNeedsRealModeOrAQuestion() throws {
        let click = try #require(ModeFact.all.first { $0.title == "The page a click opens" })
        for mode in SessionMode.allCases {
            let gate = { (confirmed: Bool) in
                DispatchPolicy.permit(for: .navigation, isScript: false, mode: mode == .real ? .real : .simulated, offline: mode == .offline,
                                      userConfirmed: confirmed) != nil
            }
            #expect(click.outcome(in: mode).leavesTheMac == gate(false), "\(mode)")
            #expect((click.outcome(in: mode) == .asks) == (gate(true) && !gate(false)), "\(mode)")
        }
    }

    @Test func nothingOfTheMacLeavesIt() {
        for mode in SessionMode.allCases {
            let local = DispatchPolicy.action(for: .content, isScript: false, mode: .simulated, offline: mode == .offline, destination: .local)
            if case .record = local { Issue.record("local content does not load in \(mode)") }
        }
        #expect(ModeFact.all.allSatisfy { fact in SessionMode.allCases.allSatisfy { fact.outcome(in: $0) != .local } || fact.real == .local })
        // Offline never sends, Simulated never does what only Real does.
        #expect(ModeFact.all.allSatisfy { !$0.offline.leavesTheMac && !$0.simulated.isRealOnly })
    }

    /// Symbols that do not exist draw nothing.
    @Test func everySymbolExists() {
        let contexts: [AdSlotMessage.Context] = [.init(), .init(format: .video), .init(format: .audio), .init(format: .native), .init(phase: .ready),
                                                 .init(phase: .noBid(reason: nil)), .init(phase: .needsRealMode("")), .init(phase: .failed("")),
                                                 .init(phase: .lost(.lostToHigherBid)), .init(phase: .preparing(""))]
        var symbols: [String] = contexts.map { AdSlotMessage($0, size: CGSize(width: 320, height: 50)).message.symbol }
        symbols += PrebidPresentation.Result.allCases.map(\.symbol)
        symbols += PrebidPresentation.setupFacts.map(\.symbol)
        symbols += SyncPresentation.noRunFacts.map(\.symbol)
        symbols += ["rectangle.3.group", "text.insert", "link", "tray", "paperplane", "network", "wifi.slash", "shield.lefthalf.filled"]
        for symbol in symbols { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)") }
    }
}
