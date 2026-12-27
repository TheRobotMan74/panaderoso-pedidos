import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'platform.dart';

/// Las tiendas donde está la app, con su insignia oficial.
///
/// Las insignias van tal cual las dan Apple y Google (así lo piden sus reglas), y la de Apple
/// primero. Viven en web/ y no en assets/: una imagen nueva en assets obligaría a sacar una
/// APK nueva.
enum AppStoreLink {
  appStore(
    name: 'App Store',
    label: 'Descárgalo en el App Store',
    url: 'https://apps.apple.com/mx/app/id6852731231',
    badge: 'insignias/app-store.png',
    aspect: 3,
  ),
  googlePlay(
    name: 'Google Play',
    label: 'Descargar en Google Play',
    url: 'https://play.google.com/store/apps/details?id=mx.panaderoso.pedidos',
    badge: 'insignias/google-play.png',
    // El archivo trae un margen transparente arriba y abajo: esto es sin él.
    aspect: 646 / 192,
  );

  const AppStoreLink({
    required this.name,
    required this.label,
    required this.url,
    required this.badge,
    required this.aspect,
  });

  final String name;
  final String label;
  final String url;
  final String badge;

  /// Cuántas veces es más ancha que alta.
  final double aspect;

  /// La de este celular. Null = es una compu.
  static AppStoreLink? get here => WebPlatform.isIos
      ? appStore
      : WebPlatform.isAndroid
      ? googlePlay
      : null;

  /// [newTab]: en la compu se abre en otra pestaña. En el celular va en la misma, para que se
  /// abra la tienda sin dejar una pestaña vacía.
  Future<void> open(BuildContext context, {required bool newTab}) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: newTab ? '_blank' : '_self',
    ).catchError((_) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('No se pudo abrir. Busca «Panaderoso» en $name.')));
    }
  }
}

/// En qué aparato se abrió la página.
enum AppPromoKind { phone, computer }

/// «Descarga la app gratis» en la pantalla de entrar (solo en la web, antes de iniciar sesión),
/// con los botones de App Store y Google Play.
class AppPromo extends StatelessWidget {
  final AppPromoKind kind;
  const AppPromo({super.key, required this.kind});

  /// La que toca en este aparato. Null = ninguna: ya es la app.
  static AppPromoKind? detect() {
    if (!kIsWeb) return null;
    return AppStoreLink.here == null ? AppPromoKind.computer : AppPromoKind.phone;
  }

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    return PanCard(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFFEFC7), Pan.mielClara],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Descarga la app gratis',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, c) {
              final wide = AppStoreLink.values.fold(0.0, (sum, s) => sum + s.aspect);
              // Las dos del mismo alto en un renglón. Apple pide al menos 40 de alto: si no
              // caben así, una abajo de la otra.
              final height = ((c.maxWidth - _gap) / wide).clamp(40.0, 46.0);
              return Wrap(
                alignment: WrapAlignment.center,
                spacing: _gap,
                runSpacing: 10,
                children: [
                  for (final s in AppStoreLink.values)
                    _Badge(store: s, height: height, newTab: kind == AppPromoKind.computer),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final AppStoreLink store;
  final double height;
  final bool newTab;
  const _Badge({required this.store, required this.height, required this.newTab});

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    link: true,
    label: store.label,
    excludeSemantics: true,
    onTap: () => store.open(context, newTab: newTab),
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Pressable(
        onTap: () => store.open(context, newTab: newTab),
        child: SizedBox(
          // Un pelito menos, para que el redondeo no las mande a dos renglones.
          width: height * store.aspect - 0.01,
          height: height,
          child: Image.network(
            store.badge,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            // Si no carga, un botón con el nombre.
            errorBuilder: (_, _, _) => Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Pan.cacao, borderRadius: BorderRadius.circular(8)),
              child: Text(
                store.name,
                textScaler: TextScaler.noScaling,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
