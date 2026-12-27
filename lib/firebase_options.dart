import 'package:firebase_core/firebase_core.dart';

import 'services/device.dart';

/// Datos del proyecto de Firebase de Panaderoso.
///
/// Se llenan una sola vez, al crear el proyecto en
/// https://console.firebase.google.com (ver README, "Configurar Firebase").
/// Estos datos no son secretos: identifican al proyecto, y la seguridad
/// la ponen las reglas de firestore.rules y storage.rules.
class DefaultFirebaseOptions {
  static const android = FirebaseOptions(
    apiKey: 'AIzaSyCRmrLFXwRUUlMsXE9SWtKUooWqYPyI3MI',
    appId: '1:1028279896674:android:2447d6c306b43811985f3b',
    messagingSenderId: '1028279896674',
    projectId: 'panaderoso',
    storageBucket: 'panaderoso.firebasestorage.app',
  );

  /// La app de iPhone del mismo proyecto. La da de alta scripts/preparar-iphone.sh.
  static const ios = FirebaseOptions(
    apiKey: 'AIzaSyD_w2p0O4xs1w4Ct9CCHLy7NJm3lBq7lD4',
    appId: '1:1028279896674:ios:e1cdfdb29e1c85a0985f3b',
    messagingSenderId: '1028279896674',
    projectId: 'panaderoso',
    storageBucket: 'panaderoso.firebasestorage.app',
    iosBundleId: 'mx.panaderoso.pedidos',
  );

  /// Los del celular donde corre la app.
  static FirebaseOptions get current => isIphoneApp ? ios : android;

  /// false mientras falten los datos de arriba.
  static bool get isConfigured => current.apiKey.isNotEmpty && current.appId.isNotEmpty;
}
