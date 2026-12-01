import CcinnOpenRTBKit
import Foundation
import Observation

/// The assistant's settings, shared by every window (Settings ▸ Assistant).
@MainActor
@Observable
final class AssistantSettings {
    static let shared = AssistantSettings()

    enum Key {
        static let provider = "assistant.provider"
        static let timeLimit = "assistant.timeLimit"
        static let retentionDays = "assistant.retentionDays"
        static let retentionCount = "assistant.retentionCount"
        static let retentionMegabytes = "assistant.retentionMegabytes"
        static func path(_ provider: AssistantProvider) -> String { "assistant.\(provider.rawValue).path" }
        static func model(_ provider: AssistantProvider) -> String { "assistant.\(provider.rawValue).model" }
    }

    static let timeLimitChoices = [60, 120, 180, 300, 600]
    static let defaultTimeLimit = 180

    @ObservationIgnored private let defaults: UserDefaults

    var provider: AssistantProvider { didSet { defaults.set(provider.rawValue, forKey: Key.provider) } }
    /// Paths the user chose; none: the detected one.
    private var paths: [AssistantProvider: String]
    private var models: [AssistantProvider: String]
    /// Seconds.
    var timeLimit: Int { didSet { defaults.set(timeLimit, forKey: Key.timeLimit) } }
    var retention: AssistantRetention {
        didSet {
            defaults.set(retention.days, forKey: Key.retentionDays)
            defaults.set(retention.count, forKey: Key.retentionCount)
            defaults.set(retention.bytes >> 20, forKey: Key.retentionMegabytes)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        provider = defaults.string(forKey: Key.provider).flatMap(AssistantProvider.init(rawValue:)) ?? .claude
        paths = AssistantProvider.allCases.reduce(into: [:]) { $0[$1] = defaults.string(forKey: Key.path($1)) }
        models = AssistantProvider.allCases.reduce(into: [:]) { $0[$1] = defaults.string(forKey: Key.model($1)) }
        func integer(_ key: String) -> Int? { defaults.object(forKey: key) == nil ? nil : defaults.integer(forKey: key) }
        timeLimit = min(3_600, max(10, integer(Key.timeLimit) ?? Self.defaultTimeLimit))
        let standard = AssistantRetention.standard
        retention = AssistantRetention(days: integer(Key.retentionDays) ?? standard.days, count: integer(Key.retentionCount) ?? standard.count,
                                       bytes: min(1_024, max(1, integer(Key.retentionMegabytes) ?? standard.bytes >> 20)) << 20)
    }

    /// The path the user chose; `nil`: the detected one is used.
    func manualPath(_ provider: AssistantProvider) -> String? {
        paths[provider].flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    func setManualPath(_ path: String?, for provider: AssistantProvider) {
        let path = path.map { CLIDetector.expanded($0) }.flatMap { $0.isEmpty ? nil : $0 }
        paths[provider] = path
        defaults.set(path, forKey: Key.path(provider))
    }

    /// `nil`: the command's own choice.
    func model(_ provider: AssistantProvider) -> String? { AssistantArguments.sanitized(models[provider]) }

    func modelText(_ provider: AssistantProvider) -> String { models[provider] ?? "" }

    func setModel(_ model: String, for provider: AssistantProvider) {
        models[provider] = model
        defaults.set(model, forKey: Key.model(provider))
    }
}
