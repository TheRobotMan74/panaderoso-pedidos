import 'dart:io' show Platform, exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../logic/app_version.dart';
import '../web/platform.dart';
import 'app_code.dart';
import 'updates.dart';

/// En qué va la app del cliente contra la versión más nueva.
enum UpdateGateState {
  /// Al día (o no se pudo saber: entonces decide el servidor al pedir).
  ok,

  /// Revisando otra vez (después de tocar «Reintentar»).
  checking,

  /// Bajando la mejora que le falta.
  downloading,

  /// La mejora ya se bajó: falta cerrar la app y volver a abrirla.
  restart,

  /// Le falta la APK nueva (solo las instaladas desde GitHub).
  apk,

  /// Versión web: hay una más nueva, falta recargar la página.
  reload,

  /// Le falta una mejora pero no se pudo bajar (sin internet, por ejemplo).
  stuck,
}

/// Revisa si la app del cliente está al día y, si no, la actualiza. Mientras no
/// esté al día no se puede pedir (si el dueño lo deja prendido en Ajustes).
///
/// Revisa al abrir la app, al volver a ella después de un rato, al abrir "Tu
/// pedido" y cuando el servidor rechaza un pedido por versión vieja.
/// La cuenta de qué falta está en logic/app_version.dart.
class UpdateGate extends ChangeNotifier with WidgetsBindingObserver {
  UpdateGate._();
  static final instance = UpdateGate._();

  UpdateGateState _state = UpdateGateState.ok;
  UpdateGateState get state => _state;

  /// La APK que le falta (en [UpdateGateState.apk]).
  NewApk? _apk;
  NewApk? get apk => _apk;

  /// true mientras le falte actualizar (no puede pedir si el dueño lo exige).
  bool get blocks => _state != UpdateGateState.ok && _state != UpdateGateState.checking;

  DateTime? _checkedAt;
  Future<void>? _running;
  bool _watching = false;

  void _set(UpdateGateState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  /// Empieza a revisar: ahorita y cada vez que vuelve a la app después de un rato.
  void start() {
    if (!kReleaseMode) return;
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
    }
    check();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // La app pudo quedarse abierta días en segundo plano: se revisa al volver.
    if (state == AppLifecycleState.resumed) check(maxAge: const Duration(minutes: 5));
  }

  /// Revisa si hay versión nueva. Con [maxAge] no vuelve a revisar si ya revisó hace menos.
  /// Al programar y en las pruebas nunca bloquea.
  Future<void> check({Duration? maxAge}) {
    if (!kReleaseMode) return Future.value();
    final running = _running;
    if (running != null) return running;
    // Ya está bajada: solo falta cerrar y abrir, no hay nada más que revisar.
    if (_state == UpdateGateState.restart) return Future.value();
    final at = _checkedAt;
    if (maxAge != null && at != null && DateTime.now().difference(at) < maxAge) return Future.value();
    return _running = _check().whenComplete(() {
      _running = null;
      _checkedAt = DateTime.now();
    });
  }

  Future<void> _check() async {
    if (kIsWeb) {
      final latest = await Updates.latestWebCode();
      _set(webNeedsReload(code: kAppCode, latest: latest) ? UpdateGateState.reload : UpdateGateState.ok);
      return;
    }
    if (!Platform.isAndroid) return _set(UpdateGateState.ok);
    final latest = await Updates.latestAndroid();
    // Sin internet o sin dato: no se bloquea aquí; al pedir, el servidor decide.
    if (latest == null) return _set(UpdateGateState.ok);
    final need = androidUpdateNeeded(
      code: kAppCode,
      installed: await Updates.installedNumber(),
      fromPlay: await Updates.installedFromPlay(),
      latest: latest,
    );
    switch (need) {
      case AndroidUpdate.none:
        _set(UpdateGateState.ok);
      case AndroidUpdate.apk:
        _apk = NewApk(latest.apk, Updates.apkUrl(latest.apk));
        _set(UpdateGateState.apk);
      case AndroidUpdate.patch:
        await _fetchPatch();
    }
  }

  Future<void> _fetchPatch() async {
    _set(UpdateGateState.downloading);
    final ready = await Updates.downloadPatch();
    _set(ready ? UpdateGateState.restart : UpdateGateState.stuck);
  }

  /// El servidor no dejó pedir porque la app está vieja ([kind]: 'mejora', 'apk',
  /// 'web' o 'vieja'). Se revisa otra vez y, si aquí no se vio, se hace lo que dijo.
  Future<void> serverSaysUpdate(String? kind) async {
    if (!kReleaseMode) return;
    _checkedAt = null;
    await check();
    if (blocks) return;
    if (kIsWeb) return _set(UpdateGateState.reload);
    if (kind == 'apk') {
      final apk = await Updates.checkNewApk();
      if (apk != null) {
        _apk = apk;
        return _set(UpdateGateState.apk);
      }
    }
    await _fetchPatch();
  }

  /// «Reintentar» cuando no se pudo bajar.
  Future<void> retry() async {
    _checkedAt = null;
    _set(UpdateGateState.checking);
    await check();
    if (_state == UpdateGateState.checking) _set(UpdateGateState.ok);
  }

  /// Cierra la app para que al abrirla otra vez ya traiga la mejora (Android).
  static void closeApp() => exit(0);

  /// Recarga la página para traer la versión nueva (web).
  static void reloadPage() => WebPlatform.reload();

  /// Solo para las capturas y las pruebas: pone un estado a mano.
  @visibleForTesting
  void debugShow(UpdateGateState s, {NewApk? apk}) {
    _apk = apk;
    _state = s;
    notifyListeners();
  }
}
