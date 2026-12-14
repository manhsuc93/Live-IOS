/*
 * Live Studio native bridge.
 *
 * One file serves both builds:
 *  - Android app  : window.LiveStudioNative (WebView JavascriptInterface)
 *  - iOS (Capacitor): window.Capacitor.Plugins.RtmpPublisher
 */
(function () {
  if (window.SucstudioliveRtmpPublisher) return;

  var listeners = [];

  window.__onNativeRtmpStatus = function (state, message) {
    listeners.slice().forEach(function (listener) {
      if (listener.name === 'rtmpStatus') {
        try { listener.cb({ state: state, message: message }); } catch (e) {}
      }
    });
  };

  function android() {
    return (window.LiveStudioNative && window.LiveStudioNative.start) ? window.LiveStudioNative : null;
  }

  // Capture the real Capacitor plugin once, before this file installs its adapter.
  var capacitorPlugin = (function () {
    try {
      var cap = window.Capacitor;
      if (!cap) return null;
      if (typeof cap.registerPlugin === 'function') {
        return cap.registerPlugin('RtmpPublisher');
      }
      return (cap.Plugins && cap.Plugins.RtmpPublisher) || null;
    } catch (e) {
      return null;
    }
  })();

  function capacitor() {
    return capacitorPlugin;
  }

  function parse(raw, fallback) {
    if (raw == null) return fallback;
    if (typeof raw === 'object') return raw;
    try { return JSON.parse(raw); } catch (e) { return fallback; }
  }

  function failure(error, fallback) {
    return new Error((error && error.message) || fallback);
  }

  var api = {
    platform: 'native',

    getCapabilities: function () {
      var a = android();
      if (a) return Promise.resolve(parse(a.getCapabilities(), { hevc: false, h264: true, native: true }));
      var c = capacitor();
      if (c && c.getCapabilities) return c.getCapabilities();
      return Promise.resolve({ hevc: false, h264: false, native: false });
    },

    start: function (opts) {
      var a = android();
      if (a) {
        return new Promise(function (resolve, reject) {
          try {
            var res = parse(a.start(JSON.stringify(opts || {})), {});
            if (res && res.ok) resolve({ message: res.message || 'Đang phát RTMP.' });
            else reject(new Error((res && res.error) || 'Không bắt đầu được RTMP.'));
          } catch (err) { reject(err); }
        });
      }
      var c = capacitor();
      if (c && c.start) {
        return c.start(opts || {}).then(function (res) {
          return { message: (res && res.message) || 'Đang phát RTMP.' };
        });
      }
      return Promise.reject(new Error('Chưa có module native RTMP Publisher.'));
    },

    stop: function () {
      var a = android();
      if (a) {
        try { a.stop(); } catch (e) {}
        return Promise.resolve();
      }
      var c = capacitor();
      if (c && c.stop) return c.stop().catch(function () {});
      return Promise.resolve();
    },

    updateOverlay: function (overlay) {
      var data = overlay || {};
      var a = android();
      if (a && a.updateOverlay) {
        try { a.updateOverlay(JSON.stringify(data)); } catch (e) {}
        return Promise.resolve();
      }
      var c = capacitor();
      if (c && c.updateOverlay) return c.updateOverlay({ overlay: data }).catch(function () {});
      return Promise.resolve();
    },

    isRunning: function () {
      var a = android();
      if (a && a.isRunning) {
        try { return Promise.resolve(!!a.isRunning()); } catch (e) {}
      }
      return Promise.resolve(false);
    },

    isAudioReady: function () {
      var a = android();
      if (a && a.isAudioReady) {
        try { return Promise.resolve(!!a.isAudioReady()); } catch (e) {}
      }
      var c = capacitor();
      if (c && c.isAudioReady) {
        return c.isAudioReady().then(function (res) {
          if (typeof res === 'boolean') return res;
          return !!(res && res.ready);
        }).catch(function () { return false; });
      }
      return Promise.resolve(false);
    },

    setMicMuted: function (muted) {
      var a = android();
      if (a && a.setMicMuted) {
        return new Promise(function (resolve, reject) {
          try {
            var res = parse(a.setMicMuted(!!muted), {});
            if (res && res.ok) resolve({ message: res.message || '', audioReady: !muted, muted: !!muted });
            else reject(new Error((res && res.error) || 'Không đổi được micro.'));
          } catch (err) { reject(err); }
        });
      }
      var c = capacitor();
      if (c && c.setMicMuted) {
        return c.setMicMuted({ muted: !!muted }).then(function (res) {
          var ready = res && typeof res.audioReady === 'boolean' ? res.audioReady : !muted;
          return { message: (res && res.message) || '', audioReady: ready, muted: !!muted };
        }).catch(function (err) { throw failure(err, 'Không đổi được micro.'); });
      }
      return Promise.reject(new Error('Bản này chưa hỗ trợ đổi micro khi đang phát.'));
    },

    switchCamera: function () {
      var a = android();
      if (a && a.switchCamera) {
        return new Promise(function (resolve, reject) {
          try {
            var res = parse(a.switchCamera(), {});
            if (res && res.ok) resolve({ message: res.message || 'Đã đổi camera.' });
            else reject(new Error((res && res.error) || 'Không đổi được camera.'));
          } catch (err) { reject(err); }
        });
      }
      var c = capacitor();
      if (c && c.switchCamera) {
        return c.switchCamera().then(function (res) {
          return { message: (res && res.message) || 'Đã đổi camera.' };
        }).catch(function (err) { throw failure(err, 'Không đổi được camera.'); });
      }
      return Promise.reject(new Error('Bản này chưa hỗ trợ đổi camera khi đang phát.'));
    },

    getMicLevel: function () {
      var a = android();
      if (a && a.getMicLevel) {
        try { return Promise.resolve(Number(a.getMicLevel()) || 0); } catch (e) {}
      }
      var c = capacitor();
      if (c && c.getMicLevel) {
        return c.getMicLevel().then(function (res) {
          if (typeof res === 'number') return res;
          return (res && typeof res.level === 'number') ? res.level : 0;
        }).catch(function () { return 0; });
      }
      return Promise.resolve(0);
    },

    addListener: function (name, cb) {
      var entry = { name: name, cb: cb };
      listeners.push(entry);
      return Promise.resolve({
        remove: function () {
          var index = listeners.indexOf(entry);
          if (index >= 0) listeners.splice(index, 1);
        }
      });
    },

    removeAllListeners: function () {
      listeners = [];
      return Promise.resolve();
    }
  };

  window.SucstudioliveRtmpPublisher = api;
  if (!capacitorPlugin) {
    window.Capacitor = window.Capacitor || {};
    window.Capacitor.Plugins = window.Capacitor.Plugins || {};
    window.Capacitor.Plugins.RtmpPublisher = api;
  }
})();
