import SwiftUI

/// Asks before Simulated mode sends one click's chain ("Follow redirects…").
struct FollowConfirmationAlert: ViewModifier {
    let session: AdSession

    func body(content: Content) -> some View {
        content.alert("Send this click?", isPresented: isPresented, presenting: session.followConfirmation) { confirmation in
            Button("Send to \(confirmation.host)") { session.confirmFollowRedirects(confirmation) }
            Button("Cancel", role: .cancel) { session.cancelFollowRedirects() }
        } message: { confirmation in
            Text(Self.message(confirmation))
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { session.followConfirmation != nil }, set: { if !$0 { session.cancelFollowRedirects() } })
    }

    static func message(_ confirmation: FollowConfirmation) -> String {
        var message = "Simulated mode sends nothing on its own. This requests the click-through from \(confirmation.host) and follows its redirects (the page's own too), "
            + "with the device's User-Agent: a live click server counts a click. The ad's trackers are still not sent."
        if confirmation.withholdsIdentifiers {
            message += " The pasted request's identifiers (advertising ID, IP address, location, consent) are sent as -1."
        }
        return message
    }
}
