import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../web/platform_web.dart';

/// Versión web: el navegador avisa cada movimiento con el evento "devicemotion".
/// En Android (Chrome) llega solo. En iPhone, Safari pide permiso con una
/// ventanita, y eso arruinaría la sorpresa: ahí se usa tocar 7 veces "Panaderoso".
class ShakeSensor {
  ShakeSensor._();

  static JSFunction? _listener;
  static Object? _owner;

  static bool get supported {
    try {
      return web.window.has('DeviceMotionEvent') && !WebPlatform.isIos;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> start(void Function(double x, double y, double z, int ms) onSample) async {
    if (!supported) return false;
    if (_listener != null) _remove();
    void onMotion(web.Event event) {
      final a = (event as web.DeviceMotionEvent).accelerationIncludingGravity;
      final x = a?.x, y = a?.y, z = a?.z;
      if (x == null || y == null || z == null) return;
      onSample(x, y, z, DateTime.now().millisecondsSinceEpoch);
    }

    _listener = onMotion.toJS;
    _owner = onSample;
    web.window.addEventListener('devicemotion', _listener);
    return true;
  }

  static void stop([Object? owner]) {
    if (owner != null && owner != _owner) return;
    _remove();
  }

  static void _remove() {
    final l = _listener;
    if (l != null) web.window.removeEventListener('devicemotion', l);
    _listener = null;
    _owner = null;
  }

  /// Vibra tantito (Chrome en Android; Safari no vibra).
  static void buzz() {
    try {
      if (web.window.navigator.has('vibrate')) web.window.navigator.vibrate(60.toJS);
    } catch (_) {}
  }
}

/// Lo que el oso recuerda en este navegador (por ejemplo, si ya encontraron el secreto).
class BearMemory {
  BearMemory._();

  static Future<String?> read(String key) async {
    try {
      return web.window.localStorage.getItem('panaderoso_oso_$key');
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, String value) async {
    try {
      web.window.localStorage.setItem('panaderoso_oso_$key', value);
    } catch (_) {}
  }
}
