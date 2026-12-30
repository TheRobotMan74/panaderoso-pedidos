import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/push.dart';
import '../ui/theme.dart';
import 'app_promo.dart';
import 'platform.dart';

/// Aviso de arriba en la versión web, ya con la sesión iniciada:
/// - En el celular: que ya hay app, con el botón a su tienda. Con la ✕ ya no vuelve a salir.
/// - Si no, donde se pueda: botón para activar los avisos de "tu pan va en camino".
class WebAppBanner extends StatefulWidget {
  final AppUser user;
  const WebAppBanner({super.key, required this.user});

  @override
  State<WebAppBanner> createState() => _WebAppBannerState();
}

enum _Kind { none, getApp, enablePush }

class _WebAppBannerState extends State<WebAppBanner> {
  static const _appKey = 'app';
  final _store = AppStoreLink.here;
  late bool _appClosed = _store == null || WebPlatform.wasClosed(_appKey);
  bool _pushClosed = false;
  bool _busy = false;

  _Kind get _kind {
    if (!_appClosed) return _Kind.getApp;
    if (!_pushClosed && WebPlatform.notificationPermission == 'default') return _Kind.enablePush;
    return _Kind.none;
  }

  void _close(_Kind kind) {
    if (kind == _Kind.getApp) WebPlatform.rememberClosed(_appKey);
    setState(() => kind == _Kind.getApp ? _appClosed = true : _pushClosed = true);
  }

  Future<void> _enable() async {
    // Sin await antes: Safari solo deja pedir permiso en el mismo toque.
    final future = Push.enableWeb(widget.user);
    setState(() => _busy = true);
    bool ok = false;
    try {
      ok = await future;
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? '¡Listo! Te avisaremos cuando tu pan vaya en camino 🐻'
              : 'No se activaron los avisos. Puedes activarlos en Ajustes → Notificaciones → Panaderoso.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = _kind;
    return AnimatedSize(
      duration: Motion.of(context, Motion.medio),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: kind == _Kind.none
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              child: Material(
                color: Pan.mielClara,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                  child: Row(
                    children: [
                      Icon(
                        kind == _Kind.getApp
                            ? Icons.install_mobile_rounded
                            : Icons.notifications_active_rounded,
                        color: Pan.caramelo,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: kind == _Kind.getApp
                            ? Text.rich(
                                TextSpan(
                                  children: [
                                    const TextSpan(
                                      text: '¡Ya tenemos app! ',
                                      style: TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                    TextSpan(
                                      text: WebPlatform.isStandalone
                                          // Si se quedan los dos, los avisos le llegan dobles.
                                          ? 'Bájala gratis, entra con tu misma cuenta y borra este ícono.'
                                          : 'Es gratis y entras con tu misma cuenta.',
                                    ),
                                  ],
                                ),
                                style: const TextStyle(fontSize: 13.5, color: Pan.cacao),
                              )
                            : const Text(
                                'Activa los avisos para saber cuando tu pan va en camino.',
                                style: TextStyle(fontSize: 13.5, color: Pan.cacao),
                              ),
                      ),
                      if (kind == _Kind.getApp)
                        TextButton(
                          onPressed: () => _store!.open(context, newTab: WebPlatform.isStandalone),
                          child: const Text('Bajarla'),
                        ),
                      if (kind == _Kind.enablePush)
                        _busy
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : TextButton(onPressed: _enable, child: const Text('Activar')),
                      IconButton(
                        tooltip: 'Cerrar',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 20, color: Pan.canela),
                        onPressed: () => _close(kind),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
