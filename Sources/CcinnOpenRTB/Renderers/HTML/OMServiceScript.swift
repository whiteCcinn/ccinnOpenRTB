import Foundation

/// What the OM service of one page needs: the verification resource the page was made for (an injected verification
/// script's own page), or nothing (an HTML creative, whose own scripts carry their parameters).
struct OMServiceConfiguration: Equatable, Sendable, Encodable {
    struct Injection: Equatable, Sendable, Encodable {
        /// `omidVerificationProperties.injectionId`, and the marker of the resource's `<script>` in the page.
        var id: String
        var vendorKey: String?
        /// Handed to the script in its `sessionStart` as `verificationParameters`.
        var verificationParameters: String?
    }

    var injection: Injection?
}

/// The simulator's OM service: this project's own JavaScript (no IAB code), speaking the protocol of the IAB OM SDK JS
/// verification client (Open-Measurement-JSClients, `verification-client.js` and `common/`), injected at document start
/// into the main frame of a creative or of a verification script's page.
///
/// - Discovery: `omid.v1_VerificationServiceCommunication.handleExportedMessage` for direct calls from the same origin;
///   `postMessage` for cross-origin frames, which find the service by the `omid_v1_present` / `omid_v1_present_app`
///   frames; `omidVerificationProperties` (`injectionId`, `injectionSource: "app"`) on an injected script's page.
/// - Messages (`omid_message_guid` / `_method` / `_version` / `_args`, methods prefixed `VerificationService.`):
///   `addSessionListener`, `addEventListener` (`media` and `video` subscribe to every media event), `sendUrl`,
///   `setTimeout` / `setInterval` and their clears; `injectJavaScriptResource` and `attest` answer "unsupported". Args
///   are arrays for clients from 1.0.3 on, JSON strings before.
/// - Events come from the native side (`publish`, an array of `{adSessionId, timestamp, type, data}`). Session events go
///   to session observers, the others to the listeners of their type; each delivery is a copy, and a session observer's
///   `sessionStart` carries its script's `verificationParameters`. A late subscriber first gets the past events it would
///   have received (geometry: only the latest). Deliveries leave in order from one queue, on the next task, as the
///   IAB service's are asynchronous.
/// - Reports to the controller over the nonce bridge (channel `om`): `ready`, each session observer, each batch of
///   listener types, the load outcome of the page's verification script, and notes (unsupported calls, a callback that
///   threw).
enum OMServiceScript {
    static func source(nonce: String, serviceName: String, configuration: OMServiceConfiguration) -> String {
        // The secret and the name first: the configuration carries bid data, never scanned for placeholders after insertion.
        template
            .replacingOccurrences(of: CreativeScripts.noncePlaceholder, with: JSLiteral.string(nonce))
            .replacingOccurrences(of: "__CCINN_OM_SERVICE__", with: JSLiteral.string(serviceName))
            .replacingOccurrences(of: "__CCINN_OM_CONFIG__", with: JSLiteral.json(configuration))
    }

    /// The attribute that marks the verification script an injected page loads, so its load outcome is reported.
    static let resourceAttribute = "data-ccinn-om-resource"

    /// The document of an injected verification script's page: the script, marked, with its injection id as the OM
    /// verification client's injector writes it (`data-injection-id`).
    static func verificationDocument(scriptURL: String, injectionID: String) -> String {
        let attributes = "src=\"\(HTMLEscaping.attribute(scriptURL))\" \(resourceAttribute)=\"\(HTMLEscaping.attribute(injectionID))\" "
            + "data-injection-id=\"\(HTMLEscaping.attribute(injectionID))\""
        return HTMLDocumentBuilder.document(for: "<script type=\"text/javascript\" \(attributes)></script>")
    }

    private static let template = #"""
    (function () {
      'use strict';
      var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.ccinn;
      if (!handler || window.__ccinnOMService) { return; }
      try { Object.defineProperty(window, '__ccinnOMService', { value: true }); } catch (e) { return; }
      var postNative = handler.postMessage.bind(handler);
      var defineSecret = Object.defineProperty;
      var NONCE = __CCINN_NONCE__;
      function post(message) { try { defineSecret(message, 'n', { __proto__: null, value: NONCE, enumerable: true, writable: false, configurable: false }); postNative(message); } catch (e) {} }
      var parse = JSON.parse;
      var stringify = JSON.stringify;
      var schedule = window.setTimeout.bind(window);
      var cancel = window.clearTimeout.bind(window);
      var repeat = window.setInterval.bind(window);
      var stopRepeat = window.clearInterval.bind(window);
      var isArray = Array.isArray;
      var config = __CCINN_OM_CONFIG__;
      var injection = config.injection || null;

      var PREFIX = 'VerificationService.';
      var SESSION_TYPES = { sessionStart: true, sessionError: true, sessionFinish: true };
      var MEDIA_TYPES = { loaded: true, start: true, firstQuartile: true, midpoint: true, thirdQuartile: true, complete: true, pause: true,
                          resume: true, bufferStart: true, bufferFinish: true, skipped: true, volumeChange: true, playerStateChange: true,
                          adUserInteraction: true };
      var MAX_HISTORY = 1000;
      var MAX_SESSION_EVENTS = 100;
      var MAX_SUBSCRIPTIONS = 500;
      var MAX_TIMERS = 500;
      var MAX_NOTES = 50;

      var history = [];
      var sessionEvents = [];
      var latestGeometry = null;
      var observers = [];
      var listeners = [];
      var queue = [];
      var flushScheduled = false;
      var timers = [];
      var noted = {};
      var noteCount = 0;
      var listenerTypes = [];
      var listenerInjection = null;
      var listenerReportScheduled = false;

      function text(value) { return typeof value === 'string' && value !== '' ? value.slice(0, 500) : null; }
      function describe(error) { try { return error && error.message ? String(error.message) : String(error); } catch (e) { return 'error'; } }
      function note(key, message) {
        if (noted[key] || noteCount >= MAX_NOTES) { return; }
        noted[key] = true;
        noteCount++;
        post({ channel: 'om', kind: 'note', text: String(message).slice(0, 1000) });
      }

      // Client versions from 1.0.3 send and expect args as arrays; older ones as JSON strings (ArgsSerDe).
      function arraysAllowed(version) {
        var match = /^(\d+)\.(\d+)\.(\d+)/.exec(typeof version === 'string' ? version : '');
        if (!match) { return false; }
        var parts = [+match[1], +match[2], +match[3]];
        var base = [1, 0, 3];
        for (var i = 0; i < 3; i++) {
          if (parts[i] > base[i]) { return true; }
          if (parts[i] < base[i]) { return false; }
        }
        return true;
      }
      function readArgs(version, args) {
        if (arraysAllowed(version)) { return isArray(args) ? args : []; }
        if (typeof args !== 'string') { return []; }
        try { var parsed = parse(args); return isArray(parsed) ? parsed : []; } catch (e) { return []; }
      }

      var communication = {
        handleExportedMessage: function (message, from) {
          if (!from || typeof from.handleExportedMessage !== 'function') { return; }
          handle(message, { direct: from });
        }
      };
      function send(endpoint, message) {
        if (endpoint.direct) { endpoint.direct.handleExportedMessage(message, communication); }
        else { endpoint.window.postMessage(message, '*'); }
      }
      function respond(endpoint, guid, version, args) {
        var message = { omid_message_guid: guid, omid_message_method: 'response', omid_message_version: version,
                        omid_message_args: arraysAllowed(version) ? args : stringify(args) };
        try { send(endpoint, message); }
        catch (e) { note('threw:' + describe(e), 'A verification script threw in an OM callback: ' + describe(e)); }
      }

      function personalize(event, subscription) {
        var copy = parse(stringify(event));
        if (copy && copy.type === 'sessionStart' && copy.data && typeof copy.data === 'object' && injection
            && (subscription.injectionId === null || subscription.injectionId === injection.id)
            && typeof injection.verificationParameters === 'string') {
          copy.data.verificationParameters = injection.verificationParameters;
        }
        return copy;
      }
      function enqueue(subscription, event) {
        queue.push({ subscription: subscription, event: event });
        if (!flushScheduled) { flushScheduled = true; schedule(flush, 0); }
      }
      function flush() {
        flushScheduled = false;
        var batch = queue;
        queue = [];
        for (var i = 0; i < batch.length; i++) {
          var subscription = batch[i].subscription;
          respond(subscription.endpoint, subscription.guid, subscription.version, [personalize(batch[i].event, subscription)]);
        }
      }
      function listens(subscription, type) {
        if (SESSION_TYPES[type]) { return false; }
        if (subscription.type === type) { return true; }
        return (subscription.type === 'media' || subscription.type === 'video') && MEDIA_TYPES[type] === true;
      }

      function subscribe(list, subscription) {
        if (observers.length + listeners.length >= MAX_SUBSCRIPTIONS) {
          note('subscriptions', 'More than ' + MAX_SUBSCRIPTIONS + ' OM subscriptions on this page: further ones are ignored');
          return false;
        }
        list.push(subscription);
        return true;
      }
      function addSessionListener(endpoint, guid, version, args) {
        var subscription = { endpoint: endpoint, guid: guid, version: version, injectionId: text(args[1]) };
        if (!subscribe(observers, subscription)) { return; }
        post({ channel: 'om', kind: 'observer', vendorKey: text(args[0]), injectionId: subscription.injectionId });
        for (var i = 0; i < sessionEvents.length; i++) { enqueue(subscription, sessionEvents[i]); }
      }
      function addEventListener(endpoint, guid, version, args) {
        var type = text(args[0]);
        if (!type) { return; }
        var subscription = { endpoint: endpoint, guid: guid, version: version, type: type, injectionId: text(args[1]) };
        if (!subscribe(listeners, subscription)) { return; }
        reportListener(type, subscription.injectionId);
        if (type === 'geometryChange') {
          if (latestGeometry) { enqueue(subscription, latestGeometry); }
          return;
        }
        for (var i = 0; i < history.length; i++) {
          if (listens(subscription, history[i].type)) { enqueue(subscription, history[i]); }
        }
      }
      function reportListener(type, injectionId) {
        if (listenerTypes.indexOf(type) < 0 && listenerTypes.length < 64) { listenerTypes.push(type); }
        listenerInjection = injectionId;
        if (listenerReportScheduled) { return; }
        listenerReportScheduled = true;
        schedule(function () {
          listenerReportScheduled = false;
          post({ channel: 'om', kind: 'listeners', types: listenerTypes, injectionId: listenerInjection });
          listenerTypes = [];
        }, 0);
      }

      function sendUrl(endpoint, guid, version, url) {
        if (typeof url !== 'string' || url === '') { respond(endpoint, guid, version, [false]); return; }
        var image = new Image();
        image.onload = function () { respond(endpoint, guid, version, [true]); };
        image.onerror = function () { respond(endpoint, guid, version, [false]); };
        image.src = url;
      }
      function timerKey(endpoint, id, interval) {
        for (var i = 0; i < timers.length; i++) {
          var timer = timers[i];
          if (timer.owner === (endpoint.direct || endpoint.window) && timer.id === id && timer.interval === interval) { return i; }
        }
        return -1;
      }
      function startTimer(endpoint, guid, version, args, interval) {
        var id = args[0];
        var delay = typeof args[1] === 'number' && isFinite(args[1]) && args[1] > 0 ? args[1] : 0;
        if (timers.length >= MAX_TIMERS) { note('timers', 'More than ' + MAX_TIMERS + ' OM service timers: further ones are ignored'); return; }
        var fire = function () { respond(endpoint, guid, version, []); };
        var handle = interval ? repeat(fire, delay) : schedule(function () {
          var index = timerKey(endpoint, id, false);
          if (index >= 0) { timers.splice(index, 1); }
          fire();
        }, delay);
        timers.push({ owner: endpoint.direct || endpoint.window, id: id, interval: interval, handle: handle });
      }
      function stopTimer(endpoint, args, interval) {
        var index = timerKey(endpoint, args[0], interval);
        if (index < 0) { return; }
        (interval ? stopRepeat : cancel)(timers[index].handle);
        timers.splice(index, 1);
      }

      function handle(message, endpoint) {
        if (!message || typeof message !== 'object') { return; }
        var guid = message.omid_message_guid;
        var method = message.omid_message_method;
        var version = message.omid_message_version;
        if (typeof guid !== 'string' || typeof method !== 'string' || typeof version !== 'string') { return; }
        if (method === 'response' || method === 'error') { return; }
        if (method.indexOf(PREFIX) !== 0) {
          if (method.indexOf('SessionService.') === 0) {
            note('session-client', 'A JavaScript OM session client called ' + method.slice(0, 100)
                 + ': the simulator runs the session natively, so session client calls are ignored');
          }
          return;
        }
        var name = method.slice(PREFIX.length);
        var args = readArgs(version, message.omid_message_args);
        switch (name) {
          case 'addSessionListener': addSessionListener(endpoint, guid, version, args); break;
          case 'addEventListener': addEventListener(endpoint, guid, version, args); break;
          case 'sendUrl': sendUrl(endpoint, guid, version, args[0]); break;
          case 'setTimeout': startTimer(endpoint, guid, version, args, false); break;
          case 'setInterval': startTimer(endpoint, guid, version, args, true); break;
          case 'clearTimeout': stopTimer(endpoint, args, false); break;
          case 'clearInterval': stopTimer(endpoint, args, true); break;
          case 'injectJavaScriptResource':
            note('inject', 'injectJavaScriptResource is for DOM-less environments; this page has a DOM, so it answers "failed"');
            respond(endpoint, guid, version, [false]);
            break;
          case 'attest':
            note('attest', 'attest() is not supported by the simulator');
            respond(endpoint, guid, version, [false, 'UNSUPPORTED_MECHANISM']);
            break;
          default:
            note('unknown:' + name.slice(0, 100), 'Unsupported OM service call: ' + name.slice(0, 100));
        }
      }

      function record(event) {
        if (!event || typeof event !== 'object' || typeof event.type !== 'string') { return; }
        var targets;
        if (SESSION_TYPES[event.type]) {
          sessionEvents.push(event);
          if (sessionEvents.length > MAX_SESSION_EVENTS) { sessionEvents.splice(1, sessionEvents.length - MAX_SESSION_EVENTS); }
          targets = observers;
        } else {
          if (event.type === 'geometryChange') { latestGeometry = event; }
          else {
            history.push(event);
            if (history.length > MAX_HISTORY) { history.splice(0, history.length - MAX_HISTORY); }
          }
          targets = listeners.filter(function (subscription) { return listens(subscription, event.type); });
        }
        for (var i = 0; i < targets.length; i++) { enqueue(targets[i], event); }
      }
      function publish(json) {
        var events;
        try { events = parse(json); } catch (e) { return; }
        if (!isArray(events)) { events = [events]; }
        for (var i = 0; i < events.length; i++) { record(events[i]); }
      }

      try {
        var namespace = window.omid;
        if (!namespace || typeof namespace !== 'object') {
          namespace = {};
          Object.defineProperty(window, 'omid', { value: namespace, writable: true, configurable: true });
        }
        Object.defineProperty(namespace, 'v1_VerificationServiceCommunication', { value: communication, writable: true, configurable: true });
      } catch (e) {}
      if (injection) {
        try {
          Object.defineProperty(window, 'omidVerificationProperties', {
            value: Object.freeze({ injectionId: injection.id, injectionSource: 'app' }), configurable: true
          });
        } catch (e) {}
        var outcomeReported = false;
        var outcome = function (event, loaded) {
          var target = event.target;
          if (outcomeReported || !target || target.tagName !== 'SCRIPT') { return; }
          if (target.getAttribute('data-ccinn-om-resource') !== injection.id) { return; }
          outcomeReported = true;
          post({ channel: 'om', kind: 'resource', injectionId: injection.id, loaded: loaded });
        };
        document.addEventListener('load', function (event) { outcome(event, true); }, true);
        document.addEventListener('error', function (event) { outcome(event, false); }, true);
      }
      window.addEventListener('message', function (event) {
        var data = event.data;
        if (!data || typeof data !== 'object' || !event.source) { return; }
        if (typeof data.omid_message_guid !== 'string') { return; }
        handle(data, { window: event.source });
      });

      // The frames a cross-origin client looks for in the top window before it posts (DetectOmid).
      function declarePresence() {
        ['omid_v1_present', 'omid_v1_present_app'].forEach(function (name) {
          try {
            if (window.frames[name]) { return; }
            var frame = document.createElement('iframe');
            frame.name = name;
            frame.id = name;
            frame.style.display = 'none';
            frame.setAttribute('sandbox', '');
            frame.setAttribute('aria-hidden', 'true');
            document.body.appendChild(frame);
          } catch (e) {}
        });
      }
      if (document.body) { declarePresence(); }
      else {
        var observer = new MutationObserver(function () {
          if (document.body) { observer.disconnect(); declarePresence(); }
        });
        observer.observe(document, { childList: true, subtree: true });
      }

      Object.defineProperty(window, __CCINN_OM_SERVICE__, { value: Object.freeze({ publish: publish }) });
      post({ channel: 'om', kind: 'ready' });
    })();
    """#
}

/// What the OM service of a page reported (channel `om`).
enum OMServiceReport: Equatable, Sendable {
    /// The service is installed in the page: events can be published.
    case ready
    /// A script registered a session observer.
    case observer(vendorKey: String?, injectionID: String?)
    /// A script subscribed to these event types (batched per task).
    case listeners(types: [String], injectionID: String?)
    /// The page's verification script loaded or failed.
    case resource(injectionID: String, loaded: Bool)
    /// Something worth a console line (an unsupported call, a callback that threw).
    case note(String)

    static let maxTypes = 64

    static func decode(_ object: [String: Any]) -> OMServiceReport? {
        func string(_ value: Any?) -> String? {
            guard let text = value as? String else { return nil }
            return String(text.prefix(1000))
        }
        switch object["kind"] as? String {
        case "ready": return .ready
        case "observer": return .observer(vendorKey: string(object["vendorKey"]), injectionID: string(object["injectionId"]))
        case "listeners":
            let types = (object["types"] as? [Any] ?? []).prefix(maxTypes).compactMap { $0 as? String }.map { String($0.prefix(100)) }
            return .listeners(types: types, injectionID: string(object["injectionId"]))
        case "resource":
            guard let id = string(object["injectionId"]), let loaded = object["loaded"] as? Bool else { return nil }
            return .resource(injectionID: id, loaded: loaded)
        case "note":
            guard let text = string(object["text"]) else { return nil }
            return .note(text)
        default:
            return nil
        }
    }
}
