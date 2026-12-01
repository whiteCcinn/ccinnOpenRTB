import RTBKit

/// What the user chose about the input in the editors. Choices belong to that input: they are never made for the user,
/// never carried over to another text, and what they change is always shown (an issue, a banner, the log).
struct InputChoices: Equatable, Sendable {
    /// What was found inside the response text and is read instead of it.
    var recovery: InputRecovery?
    /// The finds it was chosen from, to choose another.
    var offers: [InputRecovery] = []
    /// Bids whose markup is read as what it plainly is instead of as the bid says, by candidate id.
    var readings: [String: ApparentMarkup] = [:]

    func applied(to candidate: AdCandidate) -> AdCandidate {
        readings[candidate.id].map(candidate.read(as:)) ?? candidate
    }

    /// What the parse of `text` shows: `parse`, or what was found in it.
    func parsed(_ text: String, request: String?, with parse: (String, String?) -> ParsedInput) -> ParsedInput {
        guard let recovery else { return parse(text, request) }
        var parsed = InputParser.parse(text, request: request, using: recovery, reader: parse)
        parsed.recoveries = offers
        return parsed
    }
}

extension AdSession {
    /// The reading chosen for `candidate`, when the user overrode what the bid says.
    func reading(of candidate: AdCandidate) -> ApparentMarkup? { inputChoices.readings[candidate.id] }

    /// Puts the bid request found in the response's place into the Request field. The only thing the response text held:
    /// it moves; next to others: it is copied.
    func moveToRequest(_ recovery: InputRecovery) {
        guard recovery.content == .bidRequest, parsed.recoveries.contains(recovery), let request = recovery.text(in: responseText) else { return }
        requestText = request
        if recovery.place.isEmpty { responseText = "" }
    }
}
