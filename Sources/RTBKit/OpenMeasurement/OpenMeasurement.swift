import Foundation

/// Facts of the IAB Open Measurement SDK the simulator relies on (owner: kit-openrtb).
public enum OpenMeasurement {
    /// VAST 4.1 `JavaScriptResource@apiFramework` of an OM verification script.
    public static let vastAPIFramework = "omid"
    /// AdCOM / OpenRTB 2.x API framework "OMID-1".
    public static let apiFramework = 7
    /// Native 1.2 `eventtrackers` event (and the advisory's earlier method) of an OM verification script.
    public static let nativeEvent = 555
    /// `omidJsInfo.serviceVersion` of the simulator's OM service: the OM SDK version whose verification client protocol
    /// it speaks, tagged as this project's implementation (the IAB's own builds are tagged `-iab<build>`).
    public static let serviceVersion = "1.6.12-ccinnopenrtb"
}

/// An OM SDK integration partner: `omidpn` / `omidpv` in the bid request, the OM `Partner` object's name and version.
public struct OMPartner: Sendable, Hashable {
    public var name: String
    public var version: String

    public init(name: String, version: String) {
        self.name = name
        self.version = version
    }

    /// The simulator's own integration, used while Open Measurement is on and the request names none. Its version is the
    /// version of the integration, not of the app.
    public static let simulator = OMPartner(name: "CcinnOpenRTB", version: "1.0")

    /// VAST 4.1 §6.2 `[OMIDPARTNER]`: `partnerName/partnerVersion` (just the name when no version is known).
    public var macroValue: String {
        version.isEmpty ? name : name + "/" + version
    }
}
