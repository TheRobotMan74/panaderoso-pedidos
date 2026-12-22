import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'platform.dart';

/// La app en Google Play.
final playStoreUrl = Uri.parse('https://play.google.com/store/apps/details?id=mx.panaderoso.pedidos');

/// En qué aparato se abrió la página, para invitar a lo que sí le sirve.
enum AppPromoKind { android, iphone, computer }

/// Invitación de la pantalla de entrar (solo en la web, antes de iniciar sesión):
/// - Android: descargar la app en Google Play.
/// - iPhone: agregar la página a la pantalla de inicio. No estamos en la App Store, y así
///   se abre como app y le llegan los avisos.
/// - Compu: las dos cosas.
class AppPromo extends StatelessWidget {
  final AppPromoKind kind;
  const AppPromo({super.key, required this.kind});

  /// La que toca en este aparato. Null = ninguna: es la app de Android, o un iPhone
  /// que ya la abrió desde la pantalla de inicio.
  static AppPromoKind? detect() {
    if (!kIsWeb) return null;
    if (WebPlatform.isAndroid) return AppPromoKind.android;
    if (WebPlatform.isIos) return WebPlatform.isStandalone ? null : AppPromoKind.iphone;
    return AppPromoKind.computer;
  }

  @override
  Widget build(BuildContext context) => PanCard(
    margin: EdgeInsets.zero,
    padding: const EdgeInsets.all(14),
    gradient: const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFFFFEFC7), Pan.mielClara],
    ),
    child: switch (kind) {
      AppPromoKind.android => const _Offer(
        icon: Icons.phone_android_rounded,
        title: 'Baja la app',
        text: 'Gratis y con avisos de tu pedido.',
        action: _PlayButton(),
      ),
      AppPromoKind.iphone => const _Offer(
        icon: Icons.phone_iphone_rounded,
        title: 'Ponla en tu iPhone',
        text: 'Como app, con avisos de tu pedido.',
        action: _IphoneButton(),
      ),
      AppPromoKind.computer => const Column(
        children: [
          _Offer(
            icon: Icons.phone_android_rounded,
            title: 'En tu Android',
            text: 'Descarga la app gratis.',
            action: _PlayButton(newTab: true),
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Divider(height: 1, color: Color(0x33A85F06)),
          ),
          _Offer(
            icon: Icons.phone_iphone_rounded,
            title: 'En tu iPhone',
            text: 'Agrégala a tu pantalla de inicio.',
            action: _IphoneButton(fromComputer: true),
          ),
        ],
      ),
    },
  );
}

/// Un renglón: ícono, texto y su botón. En celulares muy angostos (o con la letra
/// muy grande) el botón baja a su propio renglón.
class _Offer extends StatelessWidget {
  final IconData icon;
  final String title;
  final String text;
  final Widget action;
  const _Offer({required this.icon, required this.title, required this.text, required this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: const BoxDecoration(gradient: Pan.gradienteMiel, shape: BoxShape.circle),
          child: Icon(icon, color: Pan.cacao, size: 23),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              Text(text, style: theme.textTheme.bodySmall!.copyWith(color: Pan.tostado)),
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) {
        final letter = MediaQuery.textScalerOf(context).scale(1);
        if (c.maxWidth < 300 * letter) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [info, const SizedBox(height: 10), action],
          );
        }
        return Row(
          children: [
            Expanded(child: info),
            const SizedBox(width: 10),
            action,
          ],
        );
      },
    );
  }
}

class _PlayButton extends StatelessWidget {
  /// En la compu se abre en otra pestaña. En el celular va en la misma, para que Android
  /// abra Google Play sin dejar una pestaña vacía.
  final bool newTab;
  const _PlayButton({this.newTab = false});

  Future<void> _open(BuildContext context) async {
    final ok = await launchUrl(
      playStoreUrl,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: newTab ? '_blank' : '_self',
    ).catchError((_) => false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('No se pudo abrir. Busca «Panaderoso» en Google Play.')));
    }
  }

  /// La insignia oficial de Google, sin cambiarle nada (así lo piden sus reglas). Vive en
  /// web/ y no en assets/: una imagen nueva en assets obligaría a sacar una APK nueva.
  static const _badge = 'insignias/google-play.png';

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    link: true,
    label: 'Descargar en Google Play',
    excludeSemantics: true,
    onTap: () => _open(context),
    child: Center(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: () => _open(context),
          // El archivo trae un margen transparente arriba y abajo; "cover" lo recorta.
          child: SizedBox(
            width: 148,
            height: 44,
            child: Image.network(
              _badge,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              // Si no carga, un botón con el nombre.
              errorBuilder: (_, _, _) => Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(color: Pan.cacao, borderRadius: BorderRadius.circular(8)),
                child: const Text(
                  'Google Play',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _IphoneButton extends StatelessWidget {
  final bool fromComputer;
  const _IphoneButton({this.fromComputer = false});

  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14)),
    onPressed: () =>
        showIphoneSteps(context, fromComputer: fromComputer, inAppBrowser: WebPlatform.isInAppBrowser),
    child: const Text('Ver cómo', maxLines: 1, softWrap: false),
  );
}

/// Hojita con los pasos para dejar Panaderoso como app en el iPhone.
///
/// [fromComputer]: se está viendo en la compu, primero hay que abrir la página en el iPhone.
/// [inAppBrowser]: se abrió dentro de Instagram o Facebook, primero hay que pasarla a Safari.
Future<void> showIphoneSteps(BuildContext context, {bool fromComputer = false, bool inAppBrowser = false}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => _IphoneSteps(fromComputer: fromComputer, inAppBrowser: inAppBrowser),
    );

class _IphoneSteps extends StatelessWidget {
  final bool fromComputer;
  final bool inAppBrowser;
  const _IphoneSteps({required this.fromComputer, required this.inAppBrowser});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = [
      if (fromComputer)
        (icon: Icons.public_rounded, title: 'Abre Safari en tu iPhone', text: 'Entra a panaderoso.web.app')
      else if (inAppBrowser)
        (
          icon: Icons.public_rounded,
          title: 'Abre esta página en Safari',
          text:
              'Toca los tres puntitos de arriba y elige abrir en el navegador. '
              'También puedes escribir panaderoso.web.app en Safari.',
        ),
      (
        icon: Icons.ios_share_rounded,
        title: 'Toca Compartir',
        text: 'Es el cuadrito con la flecha hacia arriba. Si no lo ves, toca primero los tres puntitos.',
      ),
      (
        icon: Icons.add_box_outlined,
        title: 'Elige «Agregar a pantalla de inicio»',
        text: 'Baja un poquito en la lista para encontrarlo, y luego toca «Agregar».',
      ),
      (
        icon: Icons.bakery_dining_rounded,
        title: 'Ábrela desde el osito',
        text: 'Ahí entras con tu cuenta y prendes los avisos de tu pan.',
      ),
    ];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, 0, 22, 20 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Center(child: BearLogo(size: 64)),
          const SizedBox(height: 10),
          Text('Panaderoso en tu iPhone', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 16),
          for (final (i, s) in steps.indexed)
            FadeSlideIn(
              index: i,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(gradient: Pan.gradienteMiel, shape: BoxShape.circle),
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(fontWeight: FontWeight.w900, color: Pan.cacao, fontSize: 16),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.title, style: theme.textTheme.titleMedium),
                          Text(s.text, style: theme.textTheme.bodyMedium!.copyWith(color: Pan.canela)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Icon(s.icon, color: Pan.caramelo, size: 28),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 4),
          HoneyButton(label: 'Entendido', onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
