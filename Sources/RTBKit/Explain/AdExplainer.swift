import Foundation

/// Explains what is on the device (pure: no I/O, the same input gives the same explanation).
public enum AdExplainer {
    public static func explain(_ input: AdExplanationInput) -> AdExplanation {
        var explanation = Self.explanation(of: input)
        explanation.deviceNoun = switch input.presentation.device.family {
        case .ctv: "TV"
        case .tablet: "tablet"
        case .iPhone, .androidPhone, .foldable, .dualScreen: "phone"
        }
        return explanation
    }

    private static func explanation(of input: AdExplanationInput) -> AdExplanation {
        switch input.stage {
        case let .idle(hasBid): AdOutcomes.nothing(input, hasBid: hasBid)
        case let .preparing(message): AdExplanation(kind: .preparing, title: message, summary: "The ad is being prepared.")
        case let .shown(bid): shown(bid, input: input)
        case let .noBid(reason): AdOutcomes.noBid(reason, input: input)
        case let .waitsForWinNotice(bid): AdOutcomes.waitsForWinNotice(bid, input: input)
        case let .failed(bid, message): AdOutcomes.failed(bid, message: message, input: input)
        case let .lost(bid, reason): AdOutcomes.lost(bid, reason: reason, input: input)
        }
    }

    private static func shown(_ bid: ExplainedBid, input: AdExplanationInput) -> AdExplanation {
        guard let facts = AdFacts(input, bid: bid) else {
            return AdOutcomes.failed(bid, message: "The bid has no markup.", input: input)
        }
        if case let .html(markup) = bid.deviceMarkup ?? bid.candidate.markup, AdMoney.isBlank(markup) {
            return AdOutcomes.failed(bid, message: "The markup is empty.", input: input)
        }
        if let code = facts.unplayable { return AdOutcomes.unplayable(facts, code: code) }
        let reader = AdEvidenceReader(facts: facts)
        let name = AdTitles.name(facts, mraidVersion: reader.mraidVersion)
        let findings = reader.findings()
        let money = AdMoney(facts: facts)
        return AdExplanation(kind: name.kind, title: name.title, shortTitle: name.short, summary: AdTitles.summary(facts),
                             evidence: findings.evidence, assumptions: findings.assumptions, steps: AdPhoneSteps(facts: facts).steps(),
                             money: money.moments(), warnings: money.warnings(), terms: AdGlossary.terms(AdGlossary.words(for: facts)))
    }
}
