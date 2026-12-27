import 'package:flutter/services.dart';

/// iPhone: agitar el celular (el secreto del oso). El iPhone avisa solo cuando lo agitan
/// (ios/Runner/AppDelegate.swift), sin leer el sensor ni pedir permiso.
class IphoneShake {
  IphoneShake._();

  static const _channel = MethodChannel('panaderoso/agitar');
  static VoidCallback? _onShake;

  static void listen(VoidCallback onShake) {
    _onShake = onShake;
    _channel.setMethodCallHandler((_) async => _onShake?.call());
  }

  /// Deja de avisarle a [onShake] (si otra pantalla ya tomó su lugar, no hace nada).
  static void stop(VoidCallback onShake) {
    if (_onShake == onShake) _onShake = null;
  }
}
