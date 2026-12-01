import Foundation

/// What takes the screen from the publisher app without a click: the user goes Home, locks the device, or a call comes in.
/// The ad is out of view and its player pauses until the app is back, as it does under what a click opens.
enum DeviceInterruption: String, CaseIterable, Identifiable, Sendable {
    case home, lock, call

    var id: String { rawValue }

    /// In a menu.
    var title: String {
        switch self {
        case .home: "Go Home"
        case .lock: "Lock the Device"
        case .call: "Incoming Call"
        }
    }

    /// In a sentence of the log.
    var name: String {
        switch self {
        case .home: "the home screen"
        case .lock: "the lock screen"
        case .call: "a phone call"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house"
        case .lock: "lock"
        case .call: "phone"
        }
    }
}
