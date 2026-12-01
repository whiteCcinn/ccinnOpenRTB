import CoreGraphics

/// The presses on the device, for the rings a recording draws. Times in seconds of the host clock, points in window points
/// from the top-left corner. Bounded.
struct TouchTrack: Equatable, Sendable {
    struct Ring: Equatable, Sendable {
        var center: CGPoint
        /// Times the resting ring's radius.
        var size: CGFloat
        var opacity: CGFloat
    }

    struct Touch: Equatable, Sendable {
        struct Place: Equatable, Sendable {
            var time: Double
            var point: CGPoint
        }

        var places: [Place]
        var ended: Double?
    }

    static let touchLimit = 24
    static let placeLimit = 240
    static let appearance = 0.10
    static let fade = 0.40
    /// A click is released within a few frames: its ring rests at least this long, seconds.
    static let shortest = 0.20

    private(set) var touches: [Touch] = []

    mutating func press(at point: CGPoint, time: Double) {
        release(time: time)
        touches.append(Touch(places: [Touch.Place(time: time, point: point)]))
        if touches.count > Self.touchLimit { touches.removeFirst(touches.count - Self.touchLimit) }
    }

    mutating func drag(to point: CGPoint, time: Double) {
        guard let last = touches.indices.last, touches[last].ended == nil else { return }
        touches[last].places.append(Touch.Place(time: time, point: point))
        if touches[last].places.count > Self.placeLimit { touches[last].places.remove(at: 1) }
    }

    mutating func release(time: Double) {
        guard let last = touches.indices.last, touches[last].ended == nil, let start = touches[last].places.first?.time else { return }
        touches[last].ended = max(time, start + Self.shortest)
    }

    /// The rings to draw at `time`.
    func rings(at time: Double) -> [Ring] {
        touches.compactMap { touch in
            guard let start = touch.places.first?.time, time >= start,
                  let place = touch.places.last(where: { $0.time <= time }) else { return nil }
            if let ended = touch.ended, time > ended {
                let faded = (time - ended) / Self.fade
                return faded < 1 ? Ring(center: place.point, size: 1 + 0.5 * faded, opacity: 1 - faded) : nil
            }
            let grown = min(1, (time - start) / Self.appearance)
            return Ring(center: place.point, size: 1.35 - 0.35 * grown, opacity: 0.4 + 0.6 * grown)
        }
    }
}
