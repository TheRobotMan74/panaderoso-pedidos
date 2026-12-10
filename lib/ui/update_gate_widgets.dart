import 'package:material_ui/material_ui.dart';

import '../services/update_gate.dart';
import 'theme.dart';
import 'update_watcher.dart' show showNewApkDialog;
import 'widgets.dart';

/// Lo que se le dice al cliente en cada caso. [forced] = el dueño exige la app al
/// día para pedir (Ajustes); si no, solo se le sugiere. El título ya trae su punto
/// (va seguido del texto en el aviso y en la tarjeta).
({String emoji, String title, String body, String? action}) updateTexts(
  UpdateGateState s, {
  required bool forced,
  int? apkNumber,
}) {
  final toOrder = forced ? ' para poder pedir' : '';
  return switch (s) {
    UpdateGateState.ok || UpdateGateState.checking => (
        emoji: '🐻',
        title: 'Revisando si hay versión nueva…',
        body: 'Tarda unos segunditos.',
        action: null,
      ),
    UpdateGateState.downloading => (
        emoji: '🐻',
        title: 'Bajando la versión nueva…',
        body: 'Tarda unos segunditos. No cierres la app.',
        action: null,
      ),
    UpdateGateState.restart => (
        emoji: '✨',
        title: '¡La versión nueva ya está lista!',
        body: 'Cierra la app y vuelve a abrirla$toOrder.',
        action: 'Cerrar la app',
      ),
    UpdateGateState.apk => (
        emoji: '📲',
        title: 'Hay una versión nueva${apkNumber == null ? '' : ' (v$apkNumber)'}.',
        body: 'Bájala$toOrder. Tu cuenta y tus pedidos se quedan igual.',
        action: 'Descargar',
      ),
    UpdateGateState.reload => (
        emoji: '✨',
        title: 'Hay una versión nueva de Panaderoso.',
        body: 'Toca «Actualizar»$toOrder. Tarda un segundo.',
        action: 'Actualizar',
      ),
    UpdateGateState.stuck => (
        emoji: '📶',
        title: 'No se pudo bajar la versión nueva.',
        body: 'Revisa tu internet y toca «Reintentar»${forced ? '. Hace falta para pedir' : ''}.',
        action: 'Reintentar',
      ),
  };
}

/// El botón de cada caso: cerrar la app, bajar la APK, recargar la página o reintentar.
Future<void> runUpdateAction(BuildContext context) async {
  final gate = UpdateGate.instance;
  switch (gate.state) {
    case UpdateGateState.restart:
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Cerrar la app'),
          content: const Text('La app se va a cerrar. Ábrela otra vez y ya tendrás la versión nueva 🐻'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ahorita no')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cerrar')),
          ],
        ),
      );
      if (ok == true) UpdateGate.closeApp();
    case UpdateGateState.apk:
      final apk = gate.apk;
      if (apk != null && context.mounted) await showNewApkDialog(context, apk);
    case UpdateGateState.reload:
      UpdateGate.reloadPage();
    case UpdateGateState.stuck:
      await gate.retry();
    case UpdateGateState.ok || UpdateGateState.checking || UpdateGateState.downloading:
      break;
  }
}

bool _spinning(UpdateGateState s) => s == UpdateGateState.downloading || s == UpdateGateState.checking;

/// Aviso arriba del menú cuando hay versión nueva. Si el dueño exige la app al día,
/// dice que es para poder pedir.
class UpdateBanner extends StatelessWidget {
  final bool forced;
  const UpdateBanner({super.key, required this.forced});

  @override
  Widget build(BuildContext context) {
    final gate = UpdateGate.instance;
    return ListenableBuilder(
      listenable: gate,
      builder: (context, _) {
        final s = gate.state;
        final show = s != UpdateGateState.ok;
        final t = updateTexts(s, forced: forced, apkNumber: gate.apk?.number);
        return AnimatedSize(
          duration: Motion.of(context, Motion.medio),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !show
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                  child: Material(
                    color: Pan.mielClara,
                    borderRadius: BorderRadius.circular(18),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                      child: Row(
                        children: [
                          Text(t.emoji, style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text.rich(
                              TextSpan(children: [
                                TextSpan(
                                    text: '${t.title} ', style: const TextStyle(fontWeight: FontWeight.w800)),
                                TextSpan(text: t.body),
                              ]),
                              style: const TextStyle(fontSize: 13.5, color: Pan.cacao),
                            ),
                          ),
                          if (_spinning(s))
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                  width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            )
                          else if (t.action != null)
                            TextButton(onPressed: () => runUpdateAction(context), child: Text(t.action!)),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// Va en lugar del botón "Hacer pedido" mientras la app no esté al día (y el dueño
/// lo exija). Con un toque se actualiza.
class UpdateRequiredCard extends StatelessWidget {
  const UpdateRequiredCard({super.key});

  @override
  Widget build(BuildContext context) {
    final gate = UpdateGate.instance;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: gate,
      builder: (context, _) {
        final s = gate.state;
        final t = updateTexts(s, forced: true, apkNumber: gate.apk?.number);
        return PanCard(
          margin: EdgeInsets.zero,
          color: const Color(0xFFFFF7E4),
          child: Column(
            children: [
              Text(t.emoji, style: const TextStyle(fontSize: 34)),
              const SizedBox(height: 6),
              Text('Actualiza la app para pedir',
                  textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                '${t.title} ${t.body}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Así siempre ves los precios, el envío y los días como están hoy.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              HoneyButton(
                icon: switch (s) {
                  UpdateGateState.restart => Icons.restart_alt_rounded,
                  UpdateGateState.apk => Icons.download_rounded,
                  UpdateGateState.stuck => Icons.refresh_rounded,
                  _ => Icons.system_update_rounded,
                },
                label: _spinning(s) ? 'Un momento…' : (t.action ?? 'Actualizar'),
                busy: _spinning(s),
                onPressed: t.action == null ? null : () => runUpdateAction(context),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// true si hay que actualizar antes de pedir: el dueño lo exige y la app no está al día.
bool mustUpdateToOrder({required bool forced}) => forced && UpdateGate.instance.blocks;

/// Para las pruebas: el texto del aviso sin armar la pantalla.
@visibleForTesting
String updateBannerText(UpdateGateState s, {required bool forced, int? apkNumber}) {
  final t = updateTexts(s, forced: forced, apkNumber: apkNumber);
  return '${t.title} ${t.body}';
}
