import SwiftUI

/// Asks before Simulated mode sends one click's chain ("Follow redirects…").
struct FollowConfirmationAlert: ViewModifier {
    let session: AdSession

    func body(content: Content) -> some View {
        content
            .alert("Send this click?", isPresented: isPresented, presenting: session.followConfirmation) { confirmation in
                Button("Send to \(confirmation.host)") { session.confirmFollowRedirects(confirmation) }
                Button("Cancel", role: .cancel) { session.cancelFollowRedirects() }
            } message: { confirmation in
                Text(Self.message(confirmation))
            }
            .modifier(LandingConfirmationAlert(session: session))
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

/// Asks before Simulated mode shows the page a confirmed click landed on ("Show the page…").
struct LandingConfirmationAlert: ViewModifier {
    let session: AdSession

    func body(content: Content) -> some View {
        content.alert("Show this page?", isPresented: isPresented, presenting: session.landingConfirmation) { confirmation in
            Button("Show \(confirmation.host)") { session.confirmShowLanding(confirmation) }
            Button("Cancel", role: .cancel) { session.cancelShowLanding() }
        } message: { _ in
            Text(Self.message)
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { session.landingConfirmation != nil }, set: { if !$0 { session.cancelShowLanding() } })
    }

    static let message = "The page is shown as the phone's browser would show it: it loads its scripts, pictures and whatever they request "
        + "(the site's own analytics too), with the device's User-Agent and no cookies of yours. The page itself is not requested again. "
        + "The ad's trackers are still not sent. Back, a render or Offline stops it."
}
