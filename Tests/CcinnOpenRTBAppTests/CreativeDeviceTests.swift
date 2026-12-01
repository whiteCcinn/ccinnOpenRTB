import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
import WebKit
@testable import CcinnOpenRTB

/// A creative's page sees the simulated device, not the Mac it runs on.
@MainActor
@Suite("Creative device (WebKit)", .serialized)
struct CreativeDeviceTests {
    private func load(_ adm: String, device: DeviceProfile, landscape: Bool = false) async throws -> (HTMLAdModel, RecordingHost, RenderRequest) {
        let host = RecordingHost(device: device)
        let model = HTMLAdModel(host: host)
        let request = RendererFixtures.request(.html(adm), device: device, placement: .interstitial, landscape: landscape)
        model.load(markup: adm, request: request, blocksNetwork: true)
        try #require(await Wait.until(timeout: .seconds(60)) { model.status == .ready })
        return (model, host, request)
    }

    private func read(_ model: HTMLAdModel, _ expression: String) async throws -> String {
        let script = "return JSON.stringify(\(expression))"
        return try await model.controller.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String ?? ""
    }

    @Test func androidIsAndroid() async throws {
        let device = try #require(DeviceCatalog.device(id: "pixel-8"))
        let (model, _, _) = try await load("<p>ad</p>", device: device)
        defer { model.teardown() }
        #expect(try await read(model, "[screen.width, screen.height, devicePixelRatio]")
            == "[\(Int(device.screenWidth.rounded())),\(Int(device.screenHeight.rounded())),\(try #require(shortest(device.scale)))]")
        #expect(try await read(model, "[navigator.platform, navigator.vendor, navigator.language]") == #"["Linux armv81","Google Inc.","en-US"]"#)
        #expect(try await read(model, "[navigator.userAgentData.platform, navigator.userAgentData.mobile]") == #"["Android",true]"#)
        let model15 = try await model.controller.webView.callAsyncJavaScript(
            "return (await navigator.userAgentData.getHighEntropyValues(['model'])).model", arguments: [:], in: nil, contentWorld: .page) as? String
        #expect(model15 == device.model)
        #expect(try await read(model, "[window.orientation, screen.orientation.type, screen.orientation.angle]") == #"[0,"portrait-primary",0]"#)
    }

    @Test func anIPhoneIsAnIPhone() async throws {
        let device = try #require(DeviceCatalog.all.first { $0.name == "iPhone 18 Pro" })
        let (model, _, _) = try await load("<p>ad</p>", device: device)
        defer { model.teardown() }
        #expect(try await read(model, "[screen.width, screen.height, devicePixelRatio]")
            == "[\(Int(device.screenWidth)),\(Int(device.screenHeight)),\(try #require(shortest(device.scale)))]")
        #expect(try await read(model, "[navigator.platform, navigator.vendor, typeof navigator.userAgentData]") == #"["iPhone","Apple Computer, Inc.","undefined"]"#)
    }

    /// Android's screen turns with the device; iOS keeps reporting the upright one. Both say so with `orientationchange`.
    @Test(arguments: [("pixel-8", true), ("iPhone 18 Pro", false)])
    func aTurn(name: String, screenTurns: Bool) async throws {
        let device = try #require(DeviceCatalog.all.first { $0.id == name || $0.name == name })
        let (model, host, request) = try await load("<script>window.turns = 0; addEventListener('orientationchange', function () { window.turns++; })</script>", device: device)
        defer { model.teardown() }
        var turned = request
        turned.landscape = true
        model.follow(turned)
        let width = Int(device.screenWidth.rounded()), height = Int(device.screenHeight.rounded())
        let told = await Wait.until(timeout: .seconds(60)) { (try? await read(model, "[window.orientation, window.turns]")) == "[90,1]" }
        #expect(told)
        #expect(try await read(model, "[screen.width, screen.height]") == (screenTurns ? "[\(height),\(width)]" : "[\(width),\(height)]"))
        #expect(try await read(model, "[screen.orientation.type, screen.orientation.angle]") == #"["landscape-primary",90]"#)
        model.follow(turned)
        model.follow(request)
        let back = await Wait.until(timeout: .seconds(60)) { (try? await read(model, "[window.orientation, window.turns]")) == "[0,2]" }
        #expect(back)
        #expect(!host.logs.contains { $0.message.hasPrefix("Reloading") })
    }

    /// Loaded on a turned device, it starts turned; frames see the device too.
    @Test func itStartsAsTheDeviceIsHeld() async throws {
        let device = try #require(DeviceCatalog.device(id: "pixel-8"))
        let (model, _, _) = try await load("<iframe srcdoc=\"<script>document.title='x';parent.postMessage([screen.width,screen.height,devicePixelRatio,navigator.platform],'*')</script>\"></iframe><script>addEventListener('message',function(e){if(Array.isArray(e.data))window.inner=e.data})</script>",
                                           device: device, landscape: true)
        defer { model.teardown() }
        let width = Int(device.screenWidth.rounded()), height = Int(device.screenHeight.rounded())
        #expect(try await read(model, "[screen.width, screen.height, window.orientation]") == "[\(height),\(width),90]")
        let inner = await Wait.until(timeout: .seconds(60)) { (try? await read(model, "window.inner || null"))?.hasPrefix("[\(height),\(width),") ?? false }
        #expect(inner)
        #expect(try await read(model, "window.inner[3]") == #""Linux armv81""#)
    }

    @Test func phonesCallAndText() {
        func supports(_ device: DeviceProfile, _ feature: String) -> Bool {
            MRAIDEnvironment(request: RendererFixtures.request(.html(""), device: device)).supports[feature] ?? false
        }
        for device in DeviceCatalog.all {
            let phone = device.family != .ctv && device.family != .tablet
            #expect(supports(device, "tel") == phone && supports(device, "sms") == phone, "\(device.name)")
            #expect(!supports(device, "calendar") && !supports(device, "storePicture") && supports(device, "inlineVideo"), "\(device.name)")
        }
    }

    /// The page cannot reach the device's global without its random name, nor change what it says.
    @Test func thePageDoesNotSeeTheController() async throws {
        let device = try #require(DeviceCatalog.device(id: "pixel-8"))
        let (model, _, _) = try await load("<p>ad</p>", device: device)
        defer { model.teardown() }
        #expect(try await read(model, "Object.keys(window).filter(function (k) { return k.indexOf('__ccinn') === 0; })") == "[]")
    }

    private func shortest(_ value: Double) -> String? {
        value == value.rounded() ? String(Int(value)) : String(value)
    }
}
