import Foundation

/// the `webxdc.js` an app finds beside its index.html, as anotherim-js protocol/webxdc.ts makes it, over a script message
/// handler in place of the window around a frame
enum WebxdcScript {
    static let bridge = "webxdc"
    /// the host's way in; `m` is its argument
    static let deliver = "if (window.__webxdcHost) window.__webxdcHost(m);"

    static func make(selfAddress: String, selfName: String, isAppSender: Bool) -> String {
        let config = JSONValue.object([
            "selfAddr": .string(selfAddress),
            "selfName": .string(selfName),
            "isAppSender": .bool(isAppSender),
            "maxPayload": .number(Double(WebxdcRules.maxPayload)),
            "maxRealtime": .number(Double(WebxdcRules.maxRealtime)),
            "interval": .number(Double(WebxdcRules.sendUpdateInterval))
        ])
        return "(\(api))(window, \(config.serialized()));\n"
    }

    /// run in every frame before the app's own code: not every engine holds a peer connection to the policy
    static let noCalls = #"""
    (function () {
        var names = ["RTCPeerConnection", "webkitRTCPeerConnection", "RTCDataChannel", "RTCSessionDescription",
            "RTCIceCandidate", "RTCRtpSender", "RTCRtpReceiver", "RTCRtpTransceiver", "RTCDtlsTransport",
            "RTCIceTransport", "RTCSctpTransport", "RTCCertificate", "RTCDTMFSender", "RTCPeerConnectionIceEvent",
            "RTCTrackEvent", "RTCDataChannelEvent", "RTCError", "RTCErrorEvent"];
        for (var i = 0; i < names.length; i++) {
            try { Object.defineProperty(window, names[i], { value: undefined, writable: false, configurable: false }); }
            catch (e) { try { delete window[names[i]]; } catch (e2) {} }
        }
        try { Object.defineProperty(Navigator.prototype, "mediaDevices", { get: function () { return undefined; }, configurable: false }); } catch (e) {}
    })();
    """#

    private static let api = #"""
    function (window, cfg) {
        'use strict';
        var document = window.document;
        var handlers = window.webkit && window.webkit.messageHandlers;
        var bridge = handlers && handlers.webxdc;
        function post(msg) { if (bridge) bridge.postMessage(msg); }
        var listener = null;
        var known = 0;
        var backlogDone = null;
        var channel = null;
        var sends = {};
        var sendSerial = 0;
        function parse(text) {
            if (typeof text !== 'string' || text === '') return null;
            try { return JSON.parse(text); } catch (e) { return null; }
        }
        function bytesOf(base64) {
            var bin = atob(base64);
            var out = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
            return out;
        }
        function base64Of(bytes) {
            var s = '';
            for (var i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
            return btoa(s);
        }
        function deliver(u) {
            if (!u || typeof u.serial !== 'number' || u.serial <= known) return;
            known = u.serial;
            if (!listener) return;
            var out = { payload: parse(u.payload), serial: u.serial, max_serial: u.max_serial };
            if (u.info) out.info = String(u.info);
            if (u.document) out.document = String(u.document);
            if (u.summary) out.summary = String(u.summary);
            try { listener(out); } catch (e) { console.error('webxdc: the update listener failed', e); }
        }
        Object.defineProperty(window, '__webxdcHost', { value: function (m) {
            if (!m) return;
            if (m.webxdc === 'updates') {
                var list = m.list || [];
                for (var i = 0; i < list.length; i++) deliver(list[i]);
                if (m.backlog && backlogDone) { var done = backlogDone; backlogDone = null; done(); }
            } else if (m.webxdc === 'realtime') {
                if (channel && channel.cb) {
                    try { channel.cb(bytesOf(m.data)); } catch (e) { console.error('webxdc: the realtime listener failed', e); }
                }
            } else if (m.webxdc === 'sent') {
                var s = sends[m.id];
                if (!s) return;
                delete sends[m.id];
                if (m.ok) s.resolve(); else s.reject(new Error(String(m.error || 'not sent')));
            }
        } });
        function byteLength(text) {
            var n = 0;
            for (var i = 0; i < text.length; i++) {
                var c = text.charCodeAt(i);
                if (c < 0x80) n += 1;
                else if (c < 0x800) n += 2;
                else if (c >= 0xd800 && c < 0xdc00 && i + 1 < text.length) { n += 4; i++; }
                else n += 3;
            }
            return n;
        }
        function toBase64(blob) {
            return new Promise(function (resolve, reject) {
                var r = new FileReader();
                r.onload = function () { resolve(String(r.result).split(',')[1] || ''); };
                r.onerror = function () { reject(r.error); };
                r.readAsDataURL(blob);
            });
        }
        window.webxdc = {
            selfAddr: String(cfg.selfAddr || ''),
            selfName: String(cfg.selfName || ''),
            isAppSender: !!cfg.isAppSender,
            isBroadcast: false,
            sendUpdateInterval: cfg.interval,
            sendUpdateMaxSize: cfg.maxPayload,
            sendUpdate: function (update) {
                update = update || {};
                var payload = JSON.stringify(update.payload === undefined ? null : update.payload);
                if (payload === undefined) payload = 'null';
                if (byteLength(payload) > cfg.maxPayload) throw new Error('webxdc: the update is larger than sendUpdateMaxSize');
                var msg = { webxdc: 'update', payload: payload };
                if (update.info) msg.info = String(update.info);
                if (update.document) msg.document = String(update.document);
                if (update.summary) msg.summary = String(update.summary);
                post(msg);
            },
            setUpdateListener: function (cb, serial) {
                listener = typeof cb === 'function' ? cb : null;
                known = typeof serial === 'number' && serial > 0 ? serial : 0;
                return new Promise(function (resolve) {
                    backlogDone = resolve;
                    post({ webxdc: 'listen', serial: known });
                });
            },
            getAllUpdates: function () { return Promise.resolve([]); },
            joinRealtimeChannel: function () {
                if (channel) throw new Error('webxdc: the realtime channel is joined already');
                var mine = { cb: null };
                channel = mine;
                post({ webxdc: 'realtime-join' });
                return {
                    setListener: function (cb) { mine.cb = typeof cb === 'function' ? cb : null; },
                    send: function (data) {
                        if (channel !== mine) throw new Error('webxdc: the realtime channel was left');
                        if (!data || Object.prototype.toString.call(data) !== '[object Uint8Array]') throw new TypeError('webxdc: realtime data is a Uint8Array');
                        if (data.length > cfg.maxRealtime) throw new Error('webxdc: realtime data is larger than 128000 bytes');
                        post({ webxdc: 'realtime', data: base64Of(data) });
                    },
                    leave: function () {
                        if (channel !== mine) return;
                        channel = null;
                        post({ webxdc: 'realtime-leave' });
                    }
                };
            },
            sendToChat: function (message) {
                message = message || {};
                var text = message.text ? String(message.text) : '';
                var f = message.file;
                var ready = Promise.resolve({ name: '', base64: '' });
                if (f) {
                    if (!f.name) return Promise.reject(new Error('webxdc: file.name is required'));
                    if (f.blob) ready = toBase64(f.blob).then(function (b) { return { name: String(f.name), base64: b }; });
                    else if (typeof f.base64 === 'string') ready = Promise.resolve({ name: String(f.name), base64: f.base64 });
                    else if (f.plainText !== undefined) ready = Promise.resolve({ name: String(f.name), base64: btoa(unescape(encodeURIComponent(String(f.plainText)))) });
                    else return Promise.reject(new Error('webxdc: the file needs blob, base64 or plainText'));
                } else if (!text) {
                    return Promise.reject(new Error('webxdc: nothing to send'));
                }
                return ready.then(function (file) {
                    return new Promise(function (resolve, reject) {
                        var id = ++sendSerial;
                        sends[id] = { resolve: resolve, reject: reject };
                        post({ webxdc: 'send-to-chat', id: id, text: text, name: file.name, base64: file.base64 });
                    });
                });
            },
            importFiles: function (filter) {
                filter = filter || {};
                return new Promise(function (resolve) {
                    var input = document.createElement('input');
                    input.type = 'file';
                    if (filter.multiple) input.multiple = true;
                    var accept = [].concat(filter.extensions || [], filter.mimeTypes || []);
                    if (accept.length) input.accept = accept.join(',');
                    input.style.display = 'none';
                    input.onchange = function () { resolve(Array.prototype.slice.call(input.files || [])); input.remove(); };
                    input.oncancel = function () { resolve([]); input.remove(); };
                    document.body.appendChild(input);
                    input.click();
                });
            }
        };
        function outside(href) { return /^(https?|mailto|xmpp):/i.test(href); }
        document.addEventListener('click', function (ev) {
            var t = ev.target;
            var a = t && t.closest ? t.closest('a[href]') : null;
            if (!a) return;
            var href = a.href || a.getAttribute('href') || '';
            if (!outside(href)) return;
            ev.preventDefault();
            post({ webxdc: 'link', url: String(href) });
        }, true);
        window.open = function (url) {
            if (url !== undefined && outside(String(url))) post({ webxdc: 'link', url: String(url) });
            return null;
        };
    }
    """#
}
