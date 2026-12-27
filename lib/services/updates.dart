import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import '../logic/app_version.dart';
import 'app_code.dart';
import 'device.dart';

/// Una APK más nueva que la instalada, publicada en GitHub Releases.
class NewApk {
  /// El número de la versión: el 25 de "Panaderoso v25".
  final int number;

  /// Enlace directo para descargar la APK.
  final Uri download;

  const NewApk(this.number, this.download);
}

/// Novedades de la app. Hay dos tipos:
///
/// - **Mejoras** (parches de Shorebird): cambios de pantallas y de lógica. Se bajan solas
///   al abrir la app y se ven la siguiente vez que se abre. No hay que instalar nada.
/// - **APK nueva**: cuando cambia algo que un parche no puede llevar (permisos, plugins,
///   imágenes, ícono). Se publica en GitHub Releases y la app ofrece descargarla.
class Updates {
  Updates._();

  static const repo = 'TheRobotMan74/panaderoso-pedidos';

  /// GitHub contesta este enlace con una redirección a la última versión (".../tag/v25").
  /// Así no se usa la API de GitHub, que tiene límite de consultas por hora.
  static final _latest = Uri.parse('https://github.com/$repo/releases/latest');

  static ShorebirdUpdater? _shorebirdInstance;
  static ShorebirdUpdater get _shorebird => _shorebirdInstance ??= ShorebirdUpdater();

  /// Enlace de descarga de la APK de la versión [number].
  static Uri apkUrl(int number) =>
      Uri.parse('https://github.com/$repo/releases/download/v$number/panaderoso.apk');

  /// Saca el número de versión de un enlace como ".../releases/tag/v25". Null si no es de una versión.
  static int? numberFromTagUrl(String url) {
    final m = RegExp(r'/releases/tag/v(\d+)/?$').firstMatch(url.trim());
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Número de la versión instalada (el de "Panaderoso v25"). 0 si no se sabe.
  static Future<int> installedNumber() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return int.tryParse(info.buildNumber) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Tienda que instaló la app en Android: "com.android.vending" es Google Play.
  static const playStore = 'com.android.vending';

  /// true si la app se instaló desde Google Play (no con la APK de GitHub).
  static Future<bool> installedFromPlay() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return isPlayInstaller(info.installerStore);
    } catch (_) {
      return false;
    }
  }

  /// true si [installer] (el que instaló la app) es Google Play.
  static bool isPlayInstaller(String? installer) => installer == playStore;

  /// La versión más nueva publicada en GitHub, o null si no hay internet o no se pudo leer.
  static Future<int?> latestPublishedNumber() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(_latest);
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
      final location = res.headers.value(HttpHeaders.locationHeader);
      return location == null ? null : numberFromTagUrl(location);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// La APK nueva si hay una más reciente que la instalada. Solo en la app instalada
  /// (no al programar ni en las pruebas).
  static Future<NewApk?> checkNewApk() async {
    // La versión web (iPhone) se actualiza sola al abrirla: no hay APK que bajar.
    if (kIsWeb || !kReleaseMode || !Platform.isAndroid) return null;
    // Instalada desde Google Play: Play se encarga de las versiones nuevas (sus reglas no
    // dejan que la app ofrezca bajar otra APK). Las mejoras de Shorebird sí llegan igual.
    if (await installedFromPlay()) return null;
    final installed = await installedNumber();
    if (installed <= 0) return null;
    final latest = await latestPublishedNumber();
    if (latest == null || latest <= installed) return null;
    return NewApk(latest, apkUrl(latest));
  }

  /// Revisa si hay una mejora y la baja. Regresa true cuando ya está bajada y solo falta
  /// cerrar y volver a abrir la app para verla.
  ///
  /// La app de todos modos baja las mejoras sola al abrirse; si ya se estaba bajando,
  /// espera a que termine (hasta [wait]).
  static Future<bool> downloadPatch({Duration wait = const Duration(seconds: 90)}) async {
    if (!kReleaseMode) return false;
    try {
      final sb = _shorebird;
      if (!sb.isAvailable) return false;
      final until = DateTime.now().add(wait);
      while (true) {
        final status = await sb.checkForUpdate();
        if (status == UpdateStatus.restartRequired) return true;
        // Al día (o sin forma de saber): no hay mejora que bajar.
        if (status != UpdateStatus.outdated) return false;
        if (DateTime.now().isAfter(until)) return false;
        try {
          await sb.update();
          continue;
        } on UpdateException catch (_) {
          // Puede que ya se estuviera bajando sola; se espera un poco y se vuelve a revisar.
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
    } catch (_) {
      return false;
    }
  }

  /// Número de la mejora puesta ahorita (1, 2, 3…), o null si no tiene ninguna.
  static Future<int?> currentPatch() async {
    if (!kReleaseMode) return null;
    try {
      final sb = _shorebird;
      if (!sb.isAvailable) return null;
      return (await sb.readCurrentPatch())?.number;
    } catch (_) {
      return null;
    }
  }

  /// Texto para mostrar en Ajustes, como "Versión 25 · mejora 2".
  static String label(int version, int? patch) => [
        if (version > 0) 'Versión $version' else 'Versión de prueba',
        if (patch != null && patch > 0) 'mejora $patch',
      ].join(' · ');

  /// Lo mismo que [label], leyendo la versión y la mejora del celular.
  static Future<String> versionLabel() async => label(await installedNumber(), await currentPatch());

  // ---------- Lo más nuevo publicado (para no dejar pedir con una app vieja) ----------

  /// version.json de la última versión de GitHub (lo pone .github/workflows/apk.yml):
  /// la APK más nueva y el sello de la última mejora de cada APK.
  static final latestAndroidUrl = Uri.parse('https://github.com/$repo/releases/latest/download/version.json');

  /// Lo más nuevo publicado para Android, o null si no hay internet o no se pudo leer.
  static Future<LatestAndroid?> latestAndroid() async {
    try {
      final res = await http.get(latestAndroidUrl).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return LatestAndroid.fromJson(jsonDecode(res.body));
    } catch (_) {
      return null;
    }
  }

  /// Sello de la versión web publicada (codigo.json, lo pone .github/workflows/web.yml).
  /// Null si no se pudo leer. Solo en la versión web.
  static Future<int?> latestWebCode() async {
    try {
      final url = Uri.base.resolve('/codigo.json?v=${DateTime.now().millisecondsSinceEpoch}');
      final res = await http.get(url).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      return parseWebCode(jsonDecode(res.body));
    } catch (_) {
      return null;
    }
  }

  /// Lo que la app le dice al servidor al pedir, para que revise que está al día
  /// (functions/index.js → faltaActualizar).
  static Future<Map<String, Object>> appInfo() async {
    if (kIsWeb) return {'codigo': kAppCode, 'web': true};
    // iPhone: las versiones nuevas las da la App Store, así que no se le exige ninguna.
    // 'play' con versión 0 es para el servidor de antes de que existiera 'ios'.
    if (isIphoneApp) {
      return {'codigo': kAppCode, 'ios': true, 'armado': await installedNumber(), 'version': 0, 'play': true};
    }
    return {
      'codigo': kAppCode,
      'version': await installedNumber(),
      'play': await installedFromPlay(),
    };
  }
}
