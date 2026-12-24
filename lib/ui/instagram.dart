import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../web/platform.dart';
import 'theme.dart';
import 'widgets.dart';

/// El Instagram de Panaderoso, sin la @. Va fijo aquí y no en Ajustes porque también sale
/// en la pantalla de entrar, y ahí todavía no se puede leer la configuración (las reglas
/// piden tener cuenta).
const instagramUser = 'panpanaderoso7';

/// El perfil. Con la app de Instagram instalada se abre ahí; si no, en el navegador.
final instagramUrl = Uri.https('www.instagram.com', '/$instagramUser/');

/// Abre el perfil de Panaderoso.
///
/// [sameTab]: en la web, abrirlo en la misma pestaña. Es para la pantalla de entrar en el
/// celular: así pasa a la app de Instagram sin dejar una pestaña vacía.
Future<void> openInstagram(BuildContext context, {bool sameTab = false}) async {
  final ok = await launchUrl(
    instagramUrl,
    mode: LaunchMode.externalApplication,
    webOnlyWindowName: sameTab ? '_self' : '_blank',
  ).catchError((_) => false);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('No se pudo abrir. Búscanos en Instagram como @$instagramUser.')));
  }
}

/// "Síguenos en Instagram", para la pantalla de entrar: lo ve quien todavía no tiene cuenta.
class InstagramPill extends StatelessWidget {
  const InstagramPill({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        backgroundColor: Pan.papel,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        minimumSize: const Size(0, 40),
      ),
      onPressed: () =>
          openInstagram(context, sameTab: kIsWeb && (WebPlatform.isAndroid || WebPlatform.isIos)),
      icon: const InstagramGlyph(size: 20, color: Pan.caramelo),
      label: const Text('Síguenos en Instagram', textAlign: TextAlign.center),
    ),
  );
}

/// El renglón de Instagram al final de la tarjeta de Contacto.
class InstagramRow extends StatelessWidget {
  const InstagramRow({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      link: true,
      label: 'Síguenos en Instagram, @$instagramUser',
      excludeSemantics: true,
      onTap: () => openInstagram(context),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: () => openInstagram(context),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(color: Pan.mielClara, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: const InstagramGlyph(size: 24, color: Pan.tostado),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Síguenos en Instagram', style: theme.textTheme.bodySmall),
                    Text('@$instagramUser', style: theme.textTheme.titleMedium),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: Pan.caramelo),
            ],
          ),
        ),
      ),
    );
  }
}

/// La camarita de Instagram, de un solo color. Va dibujada y no como imagen: una imagen
/// nueva en assets/ obligaría a sacar una APK nueva.
class InstagramGlyph extends StatelessWidget {
  final double size;
  final Color color;
  const InstagramGlyph({super.key, required this.size, required this.color});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: _GlyphPainter(color));
}

class _GlyphPainter extends CustomPainter {
  final Color color;
  const _GlyphPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    // Medidas sobre un cuadro de 24.
    final u = size.shortestSide / 24;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.16 * u;
    canvas.drawRRect(
      RRect.fromLTRBR(1.08 * u, 1.08 * u, 22.92 * u, 22.92 * u, Radius.circular(6 * u)),
      line,
    );
    canvas.drawCircle(Offset(12 * u, 12 * u), 5.08 * u, line);
    canvas.drawCircle(Offset(18.41 * u, 5.59 * u), 1.44 * u, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.color != color;
}
