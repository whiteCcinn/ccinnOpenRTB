import Foundation
import RTBKit

/// The device's screen as a creative's page reads it, as it is held now.
struct CreativeScreen: Equatable, Sendable {
    var width: Double
    var height: Double
    /// Degrees the screen is turned from how it is held upright.
    var angle: Int

    /// iOS reports the upright screen however it is held; Android the screen as it is.
    init(device: DeviceProfile, width: Double, height: Double, landscape: Bool) {
        let turned = landscape && device.family != .ctv
        let upright = device.platform == .apple && turned
        self.width = upright ? min(width, height) : width
        self.height = upright ? max(width, height) : height
        angle = turned ? 90 : 0
        isLandscape = width > height
    }

    init(device: DeviceProfile) {
        self.init(device: device, width: device.screenWidth, height: device.screenHeight, landscape: false)
    }

    var isLandscape: Bool

    /// As a JavaScript argument.
    var argument: [String: Any] {
        ["width": width.rounded(), "height": height.rounded(), "angle": angle, "type": isLandscape ? "landscape-primary" : "portrait-primary"]
    }
}

/// Makes a creative's page see the simulated device instead of the Mac: `screen`, `devicePixelRatio`, `navigator.platform`,
/// languages, vendor and Chrome's `userAgentData`, `screen.orientation` and `window.orientation`. In every frame; a turn
/// reaches the main frame (with `orientationchange`), other frames keep the screen they loaded on. The viewport is the
/// web view's own. CSS media queries on resolution stay the Mac's: WebKit has no way to change them.
enum CreativeDeviceScript {
    /// - Parameter controller: the name of the (hidden) global the app turns the screen through; random per load.
    static func source(device: DeviceProfile, screen: CreativeScreen, controller: String) -> String {
        let identity = PrebidDevice(device: device, userAgent: device.userAgent)
        var values: [String: Any] = [
            "screen": screen.argument, "pixelRatio": identity.pixelRatio, "platform": identity.platform, "languages": identity.languages,
            "vendor": identity.vendor, "handheld": device.family != .ctv, "asksForMotion": device.platform == .apple,
        ]
        if let chrome = identity.chrome {
            values["chrome"] = [
                "brands": chrome.brands.map { ["brand": $0.brand, "version": $0.version] },
                "full": chrome.brands.map { ["brand": $0.brand, "version": $0.brand == "Not_A Brand" ? "24.0.0.0" : $0.version + ".0.0.0"] },
                "mobile": chrome.mobile, "platform": chrome.platform, "platformVersion": chrome.platformVersion, "model": chrome.model,
                "version": "\(chrome.major).0.0.0",
            ] as [String: Any]
        }
        let json = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return script.replacingOccurrences(of: "__CCINN_CONTROLLER__", with: JSLiteral.string(controller))
            .replacingOccurrences(of: "__CCINN_DEVICE__", with: json.replacingOccurrences(of: "</", with: "<\\/"))
    }

    private static let script = #"""
    (function () {
      var d = __CCINN_DEVICE__;
      var current = d.screen;
      function define(target, name, get) { try { Object.defineProperty(target, name, { configurable: true, enumerable: true, get: get }); } catch (e) {} }
      function fixed(value) { return function () { return value; }; }
      var screenType = Object.getPrototypeOf(screen), navigatorType = Object.getPrototypeOf(navigator);
      ['width', 'availWidth'].forEach(function (name) { define(screenType, name, function () { return current.width; }); });
      ['height', 'availHeight'].forEach(function (name) { define(screenType, name, function () { return current.height; }); });
      define(window, 'outerWidth', function () { return current.width; });
      define(window, 'outerHeight', function () { return current.height; });
      define(window, 'devicePixelRatio', fixed(d.pixelRatio));
      define(navigatorType, 'platform', fixed(d.platform));
      define(navigatorType, 'language', fixed(d.languages[0]));
      define(navigatorType, 'languages', fixed(Object.freeze(d.languages.slice())));
      define(navigatorType, 'vendor', fixed(d.vendor));
      if (d.handheld) {
        define(window, 'orientation', function () { return current.angle; });
        if (screen.orientation) {
          var orientationType = Object.getPrototypeOf(screen.orientation);
          define(orientationType, 'type', function () { return current.type; });
          define(orientationType, 'angle', function () { return current.angle; });
        }
      }
      if (d.chrome) {
        var c = d.chrome, low = { brands: c.brands, mobile: c.mobile, platform: c.platform };
        var data = Object.freeze({
          brands: Object.freeze(c.brands.map(Object.freeze)), mobile: c.mobile, platform: c.platform,
          toJSON: function () { return low; },
          getHighEntropyValues: function (hints) {
            var all = { architecture: '', bitness: '', formFactors: [c.mobile ? 'Mobile' : 'Desktop'], fullVersionList: c.full, model: c.model,
                        platformVersion: c.platformVersion, uaFullVersion: c.version, wow64: false };
            var result = { brands: c.brands, mobile: c.mobile, platform: c.platform };
            (Array.isArray(hints) ? hints : []).forEach(function (hint) {
              if (Object.prototype.hasOwnProperty.call(all, hint)) { result[hint] = all[hint]; }
            });
            return Promise.resolve(result);
          }
        });
        define(navigatorType, 'userAgentData', fixed(data));
      }
      // A phone's motion sensors: macOS has none, and WebKit's own event (some versions have one) cannot be made by a script.
      // iOS asks before a page may read them: the simulator grants it.
      if (d.handheld) {
        var Motion = class DeviceMotionEvent extends Event {
          constructor(type, init) {
            super(type, init);
            var values = init || {};
            this.acceleration = values.acceleration || null;
            this.accelerationIncludingGravity = values.accelerationIncludingGravity || null;
            this.rotationRate = values.rotationRate || null;
            this.interval = values.interval || 0;
          }
        };
        if (d.asksForMotion) { Motion.requestPermission = function () { return Promise.resolve('granted'); }; }
        try { Object.defineProperty(window, 'DeviceMotionEvent', { configurable: true, writable: true, enumerable: false, value: Motion }); } catch (e) {}
      }
      var hidden = false;
      define(Document.prototype, 'hidden', function () { return hidden; });
      define(Document.prototype, 'visibilityState', function () { return hidden ? 'hidden' : 'visible'; });
      if (window.top !== window) { return; }
      var announce = window.dispatchEvent.bind(window);
      var schedule = window.setTimeout.bind(window);
      Object.defineProperty(window, __CCINN_CONTROLLER__, { value: {
        turn: function (next) {
          if (!next || typeof next.width !== 'number' || typeof next.height !== 'number') { return; }
          var turned = next.angle !== current.angle || next.type !== current.type;
          current = { width: next.width, height: next.height, angle: next.angle, type: next.type };
          if (!turned || !d.handheld) { return; }
          try { if (screen.orientation) { screen.orientation.dispatchEvent(new Event('change')); } } catch (e) {}
          announce(new Event('orientationchange'));
        },
        // Back and forth for about half a second, harder than shake detectors ask for (usually 10–20 m/s²).
        shake: function () {
          if (!d.handheld || !window.DeviceMotionEvent) { return; }
          for (var step = 0; step < 14; step++) {
            schedule(function (index) {
              var side = index % 2 === 0 ? 1 : -1;
              announce(new window.DeviceMotionEvent('devicemotion', {
                acceleration: { x: 26 * side, y: 12 * side, z: 4 * side },
                accelerationIncludingGravity: { x: 26 * side, y: 12 * side + 9.8, z: 4 * side },
                rotationRate: { alpha: 180 * side, beta: 120 * side, gamma: 240 * side }, interval: 0.016
              }));
            }, step * 40, step);
          }
        },
        setHidden: function (next) {
          if (hidden === (next === true)) { return; }
          hidden = next === true;
          document.dispatchEvent(new Event('visibilitychange', { bubbles: true }));
        }
      }, writable: false, configurable: false, enumerable: false });
    })();
    """#
}
