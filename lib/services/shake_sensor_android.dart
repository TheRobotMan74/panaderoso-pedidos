import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:package_info_plus/package_info_plus.dart';

import '../ui/fold_store.dart';

/// Acelerómetro de Android leído directo de Android (libandroid.so, la parte de
/// sensores que trae todo Android), sin plugins. Así el secreto del oso llega
/// como mejora automática, sin APK nueva.
///
/// Cómo funciona:
/// - La primera vez se arma una "cola" del sensor en un hilo aparte, con su propio
///   "looper" que nadie usa: así Android nunca despierta al hilo de la app por cada
///   lectura.
/// - Mientras el menú está en pantalla, un timer lee lo que juntó la cola cada
///   0.1 s (50 lecturas por segundo). Al salir de la app se apaga el sensor.
/// - Por si en algún celular raro esto truena: antes de usarlo por primera vez se
///   apunta "probando" en un archivito, y al ver que funcionó se cambia a "ok". Si
///   la app se cerró a medio camino, ya no se vuelve a intentar en ese celular (se
///   sigue pudiendo tocar 7 veces "Panaderoso").
class ShakeSensor {
  ShakeSensor._();

  static const _accelerometer = 1; // ASENSOR_TYPE_ACCELEROMETER
  static const _batch = 16;
  static const _rateUs = 20000; // una lectura cada 20 ms
  static const _guard = 'panaderoso_oso_sensor';

  static bool _failed = false;
  static bool _proven = false;
  static Future<_Native?>? _opening;
  static _Native? _native;
  static Timer? _timer;
  static bool _enabled = false;
  static void Function(double x, double y, double z, int ms)? _onSample;

  static bool get supported => Platform.isAndroid && !_failed;

  /// Prende el sensor; cada lectura llega a [onSample] (m/s² y milisegundos).
  /// Regresa false si en este celular no se puede.
  static Future<bool> start(void Function(double x, double y, double z, int ms) onSample) async {
    if (!supported) return false;
    _onSample = onSample;
    if (!_proven) {
      final before = await _readGuard();
      if (before == 'probando') {
        _failed = true;
        return false;
      }
      if (before != 'ok') await _writeGuard('probando');
    }
    final n = await (_opening ??= _open());
    if (n == null) {
      _failed = true;
      await _writeGuard('');
      return false;
    }
    _native = n;
    // Mientras se preparaba, se salió de la pantalla o de la app: no tronó nada,
    // así que la próxima vez se vuelve a intentar.
    if (_onSample != onSample) {
      if (!_proven) await _writeGuard('');
      return false;
    }
    if (!_enabled) {
      if (n.enable(n.queue, n.sensor) < 0) {
        if (!_proven) await _writeGuard('');
        return false;
      }
      n.setRate(n.queue, n.sensor, _rateUs);
      _enabled = true;
      _drain(null); // lo que quedó de la otra vez no cuenta
    }
    _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _drain(_onSample));
    if (!_proven) {
      _proven = true;
      await _writeGuard('ok');
    }
    return true;
  }

  /// Apaga el sensor. Con [owner], solo si lo prendió ese mismo [owner].
  static void stop([Object? owner]) {
    if (owner != null && owner != _onSample) return;
    _onSample = null;
    _timer?.cancel();
    _timer = null;
    final n = _native;
    if (_enabled && n != null) {
      _enabled = false;
      try {
        n.disable(n.queue, n.sensor);
      } catch (_) {}
    }
  }

  /// Vibra tantito.
  static void buzz() => HapticFeedback.heavyImpact();

  static void _drain(void Function(double x, double y, double z, int ms)? onSample) {
    final n = _native;
    if (n == null) return;
    for (var round = 0; round < 8; round++) {
      final got = n.getEvents(n.queue, n.buffer, _batch);
      if (got <= 0) return;
      if (onSample != null) {
        for (var i = 0; i < got && i < _batch; i++) {
          final e = n.buffer[i];
          if (e.type != _accelerometer) continue;
          try {
            onSample(e.data[0], e.data[1], e.data[2], e.timestamp ~/ 1000000);
          } catch (_) {}
        }
      }
      if (got < _batch) return;
    }
  }

  static Future<_Native?> _open() async {
    try {
      if (sizeOf<_SensorEvent>() != 104) return null;
      var package = '';
      try {
        package = (await PackageInfo.fromPlatform()).packageName;
      } catch (_) {}
      final made = await Isolate.run(() => _makeQueue(package));
      if (made == null) return null;
      final lib = DynamicLibrary.open('libandroid.so');
      return _Native(
        sensor: Pointer<Void>.fromAddress(made[0]),
        queue: Pointer<Void>.fromAddress(made[1]),
        enable: lib.lookupFunction<_SwitchC, _SwitchDart>('ASensorEventQueue_enableSensor'),
        disable: lib.lookupFunction<_SwitchC, _SwitchDart>('ASensorEventQueue_disableSensor'),
        setRate: lib.lookupFunction<_RateC, _RateDart>('ASensorEventQueue_setEventRate'),
        getEvents: lib.lookupFunction<_GetEventsC, _GetEventsDart>('ASensorEventQueue_getEvents'),
        buffer: calloc<_SensorEvent>(_batch),
      );
    } catch (_) {
      return null;
    }
  }

  /// Corre en un hilo aparte (otro "isolate"). Ahí se arma un looper nuevo que
  /// nadie revisa, y la cola del sensor queda colgada de él: las lecturas se
  /// juntan en la cola hasta que el timer las lee. Regresa [sensor, cola].
  static List<int>? _makeQueue(String package) {
    final lib = DynamicLibrary.open('libandroid.so');
    Pointer<Void> manager = nullptr;
    if (package.isNotEmpty && lib.providesSymbol('ASensorManager_getInstanceForPackage')) {
      final getForPackage =
          lib.lookupFunction<Pointer<Void> Function(Pointer<Utf8>), Pointer<Void> Function(Pointer<Utf8>)>(
              'ASensorManager_getInstanceForPackage');
      // El nombre se queda apartado (son unos bytes): Android lo usa mientras viva la app.
      manager = getForPackage(package.toNativeUtf8());
    }
    if (manager == nullptr) {
      manager = lib
          .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('ASensorManager_getInstance')();
    }
    if (manager == nullptr) return null;
    final sensor = lib.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Int32),
        Pointer<Void> Function(
            Pointer<Void>, int)>('ASensorManager_getDefaultSensor')(manager, _accelerometer);
    if (sensor == nullptr) return null;
    // 1 = ALOOPER_PREPARE_ALLOW_NON_CALLBACKS: la cola no necesita "callback".
    final looper =
        lib.lookupFunction<Pointer<Void> Function(Int32), Pointer<Void> Function(int)>('ALooper_prepare')(1);
    if (looper == nullptr) return null;
    // Que el looper siga vivo aunque este hilo termine.
    lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('ALooper_acquire')(looper);
    final queue = lib.lookupFunction<
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, Int32, Pointer<Void>, Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>, Pointer<Void>, int, Pointer<Void>,
            Pointer<Void>)>('ASensorManager_createEventQueue')(manager, looper, 1, nullptr, nullptr);
    if (queue == nullptr) return null;
    return [sensor.address, queue.address];
  }

  static Future<String?> _readGuard() async {
    try {
      return (await FoldStore.read(name: _guard))?.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeGuard(String value) async {
    try {
      await FoldStore.write(value, name: _guard);
    } catch (_) {}
  }
}

/// Lo que el oso recuerda en este celular (por ejemplo, si ya encontraron el secreto).
class BearMemory {
  BearMemory._();

  static Future<String?> read(String key) async {
    try {
      return (await FoldStore.read(name: 'panaderoso_oso_$key'))?.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String key, String value) async {
    try {
      await FoldStore.write(value, name: 'panaderoso_oso_$key');
    } catch (_) {}
  }
}

/// Una lectura del sensor tal como la entrega Android (`ASensorEvent`, 104 bytes).
final class _SensorEvent extends Struct {
  @Int32()
  external int version;
  @Int32()
  external int sensor;
  @Int32()
  external int type;
  @Int32()
  external int reserved0;
  @Int64()
  external int timestamp;
  @Array(16)
  external Array<Float> data;
  @Uint32()
  external int flags;
  @Array(3)
  external Array<Int32> reserved1;
}

typedef _SwitchC = Int32 Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _SwitchDart = int Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _RateC = Int32 Function(Pointer<Void> queue, Pointer<Void> sensor, Int32 usec);
typedef _RateDart = int Function(Pointer<Void> queue, Pointer<Void> sensor, int usec);
typedef _GetEventsC = IntPtr Function(Pointer<Void> queue, Pointer<_SensorEvent> events, Size count);
typedef _GetEventsDart = int Function(Pointer<Void> queue, Pointer<_SensorEvent> events, int count);

class _Native {
  final Pointer<Void> sensor;
  final Pointer<Void> queue;
  final _SwitchDart enable;
  final _SwitchDart disable;
  final _RateDart setRate;
  final _GetEventsDart getEvents;
  final Pointer<_SensorEvent> buffer;

  _Native({
    required this.sensor,
    required this.queue,
    required this.enable,
    required this.disable,
    required this.setRate,
    required this.getEvents,
    required this.buffer,
  });
}
