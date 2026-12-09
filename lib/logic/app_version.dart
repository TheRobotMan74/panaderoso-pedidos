/// ¿La app del cliente está al día? Para pedir hay que tener la versión más nueva.
///
/// Cada vez que se publica algo (una mejora, una APK nueva o la versión web), la
/// acción de GitHub le pone un sello al código: la hora del cambio, en segundos
/// (services/app_code.dart). Y anota el sello más nuevo:
/// - Android: en version.json, dentro de la última versión de GitHub Releases. Ahí va
///   el número de la APK más nueva y el sello de la última mejora de cada APK.
/// - Web: en panaderoso.web.app/codigo.json.
///
/// El servidor (functions/index.js → faltaActualizar) hace exactamente la misma cuenta
/// antes de aceptar un pedido, así una app vieja no puede pedir aunque quiera.
library;

/// Lo más nuevo publicado para Android (el version.json de GitHub).
class LatestAndroid {
  /// Número de la APK más nueva (el 90 de "Panaderoso v90").
  final int apk;

  /// Sello del código más nuevo de cada APK: {85: sello de su última mejora, 90: …}.
  /// Así, a quien tiene la APK 85 de Google Play se le pide la última mejora de la 85,
  /// que es lo más nuevo que puede tener mientras Play no le da la 90.
  final Map<int, int> codeByApk;

  const LatestAndroid({required this.apk, this.codeByApk = const {}});

  /// Lee el version.json. Null si no trae lo necesario.
  static LatestAndroid? fromJson(Object? json) {
    if (json is! Map) return null;
    final apk = json['apk'];
    if (apk is! num || apk <= 0) return null;
    final raw = json['mejoras'];
    final codes = <int, int>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final n = int.tryParse('$k');
        if (n != null && v is num) codes[n] = v.toInt();
      });
    }
    return LatestAndroid(apk: apk.toInt(), codeByApk: codes);
  }
}

/// Lo que le falta a una app de Android para poder pedir.
enum AndroidUpdate {
  /// Nada: está al día.
  none,

  /// Una mejora (parche): se baja sola y se ve al cerrar y abrir la app.
  patch,

  /// Una APK nueva (solo las que se instalaron desde GitHub; Play se encarga de las suyas).
  apk,
}

/// Qué le falta a la app de Android con el sello [code], instalada como APK número
/// [installed] ([fromPlay] si vino de Google Play), contra lo más nuevo [latest].
AndroidUpdate androidUpdateNeeded({
  required int code,
  required int installed,
  required bool fromPlay,
  required LatestAndroid latest,
}) {
  if (!fromPlay && installed > 0 && latest.apk > installed) return AndroidUpdate.apk;
  final need = latest.codeByApk[installed] ?? 0;
  return code < need ? AndroidUpdate.patch : AndroidUpdate.none;
}

/// Sello de la versión web publicada (el codigo.json de la página). Null si no se sabe.
int? parseWebCode(Object? json) {
  if (json is! Map) return null;
  final c = json['codigo'];
  return c is num && c > 0 ? c.toInt() : null;
}

/// La página abierta es más vieja que la publicada: hay que recargarla.
bool webNeedsReload({required int code, required int? latest}) => latest != null && code < latest;
