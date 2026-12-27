import 'package:flutter/foundation.dart';

/// La app instalada desde la App Store (no la página abierta en Safari).
bool get isIphoneApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// La app instalada en Android. Es la única desde la que se reparte: ahí la ubicación
/// se sigue compartiendo con la pantalla apagada (ver services/tracker.dart).
bool get isAndroidApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
