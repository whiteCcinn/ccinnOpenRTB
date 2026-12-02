import RTBKit

/// What each mode does with one kind of request: README's "Offline, Simulated and Real" in short, row by row. The rows that
/// go through the network gate name their categories, so a test holds them to `DispatchPolicy`.
struct ModeFact: Identifiable, Equatable, Sendable {
    enum Outcome: String, Sendable {
        case recorded = "Recorded"
        case notRun = "Not run"
        case notLoaded = "Not loaded"
        case blocked = "Blocked"
        case notSent = "Not sent"
        case asks = "Asks first"
        case loaded = "Loaded"
        case sent = "Sent"
        case run = "Run"
        case allowed = "Allowed"
        case followed = "Followed"
        case local = "On this Mac"

        /// It leaves the Mac without another question.
        var leavesTheMac: Bool {
            switch self {
            case .loaded, .sent, .run, .allowed, .followed: true
            case .recorded, .notRun, .notLoaded, .blocked, .notSent, .asks, .local: false
            }
        }

        /// Trackers, or scripts and pages that count: what only Real mode does.
        var isRealOnly: Bool {
            switch self {
            case .run, .allowed, .followed: true
            default: false
            }
        }
    }

    var title: String
    var detail: String
    var offline: Outcome
    var simulated: Outcome
    var real: Outcome
    /// What the gate calls these requests.
    var categories: [TrackerCategory] = []

    var id: String { title }

    func outcome(in mode: SessionMode) -> Outcome {
        switch mode {
        case .offline: offline
        case .simulated: simulated
        case .real: real
        }
    }

    static let all = [
        ModeFact(title: "Trackers and notices", detail: "nurl, burl, lurl, impressions, viewability, VAST events, clicks, errors",
                 offline: .recorded, simulated: .recorded, real: .sent,
                 categories: [.win, .billing, .loss, .impression, .viewability, .event, .click, .error, .verification]),
        ModeFact(title: "Tracker scripts", detail: "Native and AdCOM JavaScript trackers, Open Measurement verification scripts",
                 offline: .notRun, simulated: .notRun, real: .run),
        ModeFact(title: "An HTML creative’s own requests", detail: "Its scripts, pixels, fetch and beacons",
                 offline: .blocked, simulated: .blocked, real: .allowed),
        ModeFact(title: "Ad content", detail: "VAST tags and wrappers, images, media, markup by reference (display.curl)",
                 offline: .notLoaded, simulated: .loaded, real: .loaded, categories: [.content]),
        ModeFact(title: "Markup in the win notice", detail: "A bid with a nurl and no adm: the win notice is a tracker",
                 offline: .notLoaded, simulated: .notLoaded, real: .loaded, categories: [.win]),
        ModeFact(title: "The page a click opens", detail: "And its redirects, and the page it ends on, shown in the in-app browser. Simulated: Follow redirects… sends one click and Show the page… shows it, each after a question",
                 offline: .recorded, simulated: .asks, real: .followed),
        ModeFact(title: "Store page listings", detail: "Fetched by the app id alone, never with the click’s link",
                 offline: .notLoaded, simulated: .loaded, real: .loaded, categories: [.content]),
        ModeFact(title: "What you send yourself", detail: "The Client’s Send, a Sync run, a Prebid auction",
                 offline: .notSent, simulated: .sent, real: .sent, categories: [.bidRequest, .userSync]),
        ModeFact(title: "data: URLs and built-in samples", detail: "Decoded or generated here",
                 offline: .local, simulated: .local, real: .local),
    ]
}
