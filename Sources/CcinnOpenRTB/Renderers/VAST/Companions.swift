import CoreGraphics
import Foundation
import RTBKit

/// How a companion is drawn: kit-vast's `VASTCompanion.displayResource`, as the view needs it.
enum CompanionResource: Equatable, Sendable {
    /// An image `StaticResource`, fetched as content.
    case image(url: String)
    /// `HTMLResource`, in the creative web view.
    case html(String)
    /// `IFrameResource`, loaded in the creative web view (subject to the Simulated-mode sandbox).
    case iframe(url: String)
    /// A script `StaticResource`, drawn as `<script src>` in the creative web view.
    case script(url: String)
}

struct CompanionChoice: Equatable, Sendable {
    var companionIndex: Int
    var companion: VASTCompanion
    var resource: CompanionResource

    /// Whether the tracking plan opens the CompanionClickThrough (`.companionClick`): kit-vast's predicate, the one the
    /// plan uses, so exactly one navigation follows a click. Otherwise the companion opens its own and the player records it.
    var playerOpensClickThrough: Bool { companion.playerOpensClickThrough }

    var isImage: Bool { if case .image = resource { true } else { false } }

    /// The declared size, when both dimensions are positive.
    var declaredSize: CGSize? {
        guard let width = companion.width, let height = companion.height, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}

enum CompanionPicker {
    private static let defaultSize = CGSize(width: 300, height: 250)

    /// The resource to draw: exactly kit-vast's `displayResource` (decisions "Renderer contract rulings"), the rule the
    /// tracking plan also follows. A StaticResource there is either an image (`playerOpensClickThrough`) or a script.
    static func resource(of companion: VASTCompanion) -> CompanionResource? {
        switch companion.displayResource {
        case nil:
            return nil
        case let .html(markup)?:
            return .html(markup)
        case let .iframe(url)?:
            return .iframe(url: url.trimmingCharacters(in: .whitespacesAndNewlines))
        case let .staticResource(url, _)?:
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            return companion.playerOpensClickThrough ? .image(url: trimmed) : .script(url: trimmed)
        }
    }

    private static func choices(_ companions: [IndexedCompanion]) -> [CompanionChoice] {
        companions.compactMap { indexed in
            resource(of: indexed.companion).map {
                CompanionChoice(companionIndex: indexed.companionIndex, companion: indexed.companion, resource: $0)
            }
        }
    }

    private static func best(_ choices: [CompanionChoice], score: (CGSize) -> Double?) -> CompanionChoice? {
        var best: (choice: CompanionChoice, score: Double)?
        for choice in choices {
            guard let score = score(choice.declaredSize ?? defaultSize) else { continue }
            if best.map({ score > $0.score }) ?? true { best = (choice, score) }
        }
        return best?.choice
    }

    /// The largest renderable companion that fits `fitting` (below the player); any size when `fitting` is `nil`. Ties keep
    /// document order.
    static func pick(_ companions: [IndexedCompanion], fitting: CGSize?) -> CompanionChoice? {
        best(choices(companions)) { size in
            if let fitting, size.width > fitting.width || size.height > fitting.height { return nil }
            return Double(size.width * size.height)
        }
    }

    /// The companion shown while a full-screen video plays: only one that asks for it (`renderingMode` concurrent). The
    /// others are end cards, as in-app players show them — and so are viewed at the end, not at the start.
    static func pickBeside(_ companions: [IndexedCompanion], fitting: CGSize) -> CompanionChoice? {
        pick(companions.filter { $0.companion.renderingMode == .concurrent }, fitting: fitting)
    }

    /// The end card for a screen: an `end-card` companion before any other, never a `concurrent` one; of those the one that
    /// covers most of the screen when scaled to fit it — a portrait card on a portrait screen. Of the same shape, the
    /// larger.
    static func pickEndCard(_ companions: [IndexedCompanion], on screen: CGSize) -> CompanionChoice? {
        let candidates = choices(companions).filter { $0.companion.renderingMode != .concurrent }
        let declared = candidates.filter { $0.companion.renderingMode == .endCard }
        return best(declared.isEmpty ? candidates : declared) { size in
            let covered = CompanionArrangement.scaled(size, toFit: screen)
            let area = Double(size.width * size.height)
            // The shape decides; the area only between cards of the same shape.
            return (Double(covered.width * covered.height) * 1_000).rounded() + area / (area + 1)
        }
    }
}

/// The document an HTML / iframe / script companion is drawn in (values escaped).
enum CompanionDocument {
    static func html(for resource: CompanionResource) -> String {
        switch resource {
        case let .html(markup):
            HTMLDocumentBuilder.document(for: markup)
        case let .iframe(url):
            HTMLDocumentBuilder.document(for: """
            <iframe src="\(HTMLEscaping.attribute(url))" style="border:0;width:100%;height:100%;display:block" scrolling="no"></iframe>
            """)
        case let .script(url):
            HTMLDocumentBuilder.document(for: "<script src=\"\(HTMLEscaping.attribute(url))\"></script>")
        case let .image(url):
            HTMLDocumentBuilder.document(for: "<img src=\"\(HTMLEscaping.attribute(url))\" style=\"max-width:100%\">")
        }
    }
}

/// Where the player and a companion go inside the ad's area (pure). The companion sits under a full-width player when
/// both fit; otherwise the player fills the area and the companion waits for the end card.
struct CompanionArrangement: Equatable {
    static let spacing: CGFloat = 12

    var playerFrame: CGRect
    var companionFrame: CGRect?

    static func make(container: CGSize, videoAspect: Double, companion: CGSize?, isCTV: Bool) -> CompanionArrangement {
        let width = clean(container.width)
        let height = clean(container.height)
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        guard !isCTV, let companion, videoAspect.isFinite, videoAspect > 0, width > 0 else {
            return CompanionArrangement(playerFrame: full, companionFrame: nil)
        }
        let playerHeight = width / videoAspect
        let remaining = height - playerHeight - spacing
        guard companion.width <= width, companion.height <= remaining else {
            return CompanionArrangement(playerFrame: full, companionFrame: nil)
        }
        let companionFrame = CGRect(x: ((width - companion.width) / 2).rounded(), y: playerHeight + spacing, width: companion.width,
                                    height: companion.height)
        return CompanionArrangement(playerFrame: CGRect(x: 0, y: 0, width: width, height: playerHeight), companionFrame: companionFrame)
    }

    /// The room under a full-width 16:9 player.
    static func roomBelowPlayer(in container: CGSize) -> CGSize? {
        let width = clean(container.width)
        let remaining = clean(container.height) - width * 9 / 16 - spacing
        return width > 0 && remaining > 0 ? CGSize(width: width, height: remaining) : nil
    }

    /// `size` scaled to the largest that fits `container`, whole points; zero without a size.
    static func scaled(_ size: CGSize, toFit container: CGSize) -> CGSize {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return .zero }
        let scale = min(clean(container.width) / size.width, clean(container.height) / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// How an end card of `declared` size fills the screen: a picture is scaled to fit it; a document keeps the size it was
    /// made for, scaled down when it does not fit.
    static func endCardSize(declared: CGSize?, isImage: Bool, on screen: CGSize) -> CGSize {
        guard let declared, declared.width > 0, declared.height > 0 else { return screen }
        let fitted = scaled(declared, toFit: screen)
        if isImage || declared.width > screen.width || declared.height > screen.height { return fitted }
        return declared
    }

    private static func clean(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(0, value) : 0
    }
}

enum HTMLEscaping {
    /// Text safe inside a double-quoted HTML attribute or element content.
    static func attribute(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": escaped += "&amp;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            default: escaped.append(character)
            }
        }
        return escaped
    }
}
