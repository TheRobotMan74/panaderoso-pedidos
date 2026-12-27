import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/geo.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/device.dart';
import '../../services/repo.dart';
import '../../services/tracker.dart';
import '../theme.dart';
import '../widgets.dart';

/// Arriba de los pedidos: "Empezar a repartir" / "Terminar reparto".
class DeliveryBanner extends StatefulWidget {
  const DeliveryBanner({super.key});

  @override
  State<DeliveryBanner> createState() => _DeliveryBannerState();
}

class _DeliveryBannerState extends State<DeliveryBanner> {
  final _tracker = DeliveryTracker.instance;
  bool _busy = false;

  /// Para saber si hoy es día especial (entrega en un punto) y mostrar "Ya llegué".
  late final Stream<List<DeliveryDay>> _days = Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now()));

  Future<void> _arrived(DeliveryDay day) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Ya llegaste a ${day.pickup!.name}?'),
        content: const Text('A tus clientes de hoy les llega el aviso de que ya estás ahí.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Todavía no')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, avisar')),
        ],
      ),
    );
    if (ok != true) return;
    await Repo.instance.markArrivedAtPickup(day.date);
    _toast('Listo, les avisamos que ya llegaste a ${day.pickup!.name} 📍');
  }

  @override
  void initState() {
    super.initState();
    _tracker.onAutoStop = _toast;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Hoy puede haber varios repartos (Acuity a las 7:45, a domicilio al
  /// mediodía…): si hay pedidos en más de uno, el dueño elige cuál empieza.
  Future<String?> _pickReparto(List<BakeryOrder> pending) async {
    final ids = pending.map((o) => o.deliveryDate).toSet();
    if (ids.length == 1) return ids.single;
    final days = (await Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now())).first)
        .where((d) => ids.contains(d.date))
        .toList()
      ..sort(compareDays);
    final known = days.map((d) => d.date).toSet();
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('¿Qué reparto empiezas?'),
        children: [
          for (final (id, label) in [
            for (final d in days) (d.date, repartoShort(d)),
            for (final id in ids.where((i) => !known.contains(i))) (id, 'Otro reparto'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, id),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delivery_dining_rounded, color: Pan.caramelo),
                title: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(() {
                  final n = pending.where((o) => o.deliveryDate == id).length;
                  return '$n ${n == 1 ? 'pedido' : 'pedidos'}';
                }()),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _start({bool resume = false}) async {
    setState(() => _busy = true);
    try {
      final problem = await DeliveryTracker.checkPermission();
      if (problem != null) return _toast(problem);

      final cfg = await Repo.instance.config().first;
      if (resume) {
        final info = await Repo.instance.tracking().first;
        final day = info.date.isEmpty ? dateKey(DateTime.now()) : info.date;
        await _tracker.start(day: day, alertMeters: cfg.nearAlertMeters, resume: true);
        return;
      }

      final all = await DeliveryTracker.pendingToday();
      if (all.isEmpty) return _toast('No hay pedidos pendientes para hoy.');
      final day = await _pickReparto(all);
      if (day == null) return;
      final pending = all.where((o) => o.deliveryDate == day).toList();
      final several = all.length != pending.length;

      final confirmed = pending.where((o) => o.status == OrderStatus.confirmado).length;
      final unconfirmed = pending.where((o) => o.status == OrderStatus.recibido).length;
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Empezar a repartir?'),
          content: Text(
            'Tus ${pending.length} clientes ${several ? 'de este reparto' : 'de hoy'} podrán ver en el mapa por dónde vas, '
            'y les llegará un aviso cuando estés cerca.\n\n'
            '${confirmed > 0 ? '$confirmed pedidos confirmados pasan a "En camino".\n' : ''}'
            '${unconfirmed > 0 ? '$unconfirmed pedidos siguen sin confirmar.\n' : ''}'
            '\nSe cierran los pedidos ${several ? 'de este reparto' : 'para hoy'}. '
            'Verás una notificación fija mientras compartes. '
            'Al entregar el último pedido se deja de compartir solo.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, salir')),
          ],
        ),
      );
      if (ok != true) return;
      await _tracker.start(day: day, alertMeters: cfg.nearAlertMeters);
    } catch (e) {
      _toast('No se pudo empezar el reparto ($e)');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    setState(() => _busy = true);
    try {
      await _tracker.stop();
      _toast('Listo, ya no se comparte tu ubicación.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _tracker,
      builder: (context, _) => StreamBuilder<List<DeliveryDay>>(
        stream: _days,
        builder: (context, daysSnap) => StreamBuilder<TrackingInfo>(
          stream: Repo.instance.tracking(),
          builder: (context, snap) {
            final info = snap.data ?? const TrackingInfo();
            final today = (daysSnap.data ?? const <DeliveryDay>[])
                .where((d) => d.date == (info.date.isEmpty ? dateKey(DateTime.now()) : info.date))
                .firstOrNull;
            final pickupDay = today != null && today.isPickup ? today : null;
            final Widget child;
            if (!isAndroidApp) {
              // En la compu no hay GPS del carro y el iPhone no comparte la ubicación con
              // la pantalla apagada: el reparto en vivo se hace desde el Android. Aquí solo
              // se ve cómo va.
              child = info.active
                  ? _box(
                      key: const ValueKey('web-repartiendo'),
                      gradient: const LinearGradient(colors: [Color(0xFF6E9A5C), Color(0xFF4F7A40)]),
                      leading: const PulseDot(color: Colors.white, size: 12),
                      title: pickupDay != null
                          ? (pickupDay.arrived
                              ? 'En ${pickupDay.pickup!.name}'
                              : 'Rumbo a ${pickupDay.pickup!.name}')
                          : (kIsWeb ? 'Repartiendo desde tu celular' : 'Repartiendo desde tu otro celular'),
                      subtitle: '${info.viewers.length} clientes ven por dónde vas'
                          '${info.updatedAt != null ? ' · ubicación ${agoLabel(info.updatedAt, DateTime.now())}' : ''}',
                      light: true,
                      action: const Icon(Icons.phone_android_rounded, color: Colors.white),
                    )
                  : _box(
                      key: const ValueKey('web-celular'),
                      color: Pan.mielClara.withValues(alpha: 0.55),
                      leading: const Icon(Icons.phone_android_rounded, size: 30, color: Pan.caramelo),
                      title: kIsWeb
                          ? 'El reparto se hace desde tu celular'
                          : 'El reparto se hace desde tu otro celular',
                      subtitle: 'Para que tus clientes vean por dónde vas, toca "Empezar a repartir" '
                          'en ${kIsWeb ? 'Panaderoso de tu Android' : 'el celular con el que repartes'}. '
                          'Aquí verás cómo va.',
                      action: const SizedBox.shrink(),
                    );
            } else if (_tracker.running && pickupDay != null) {
              child = _box(
                key: const ValueKey('repartiendo-punto'),
                gradient: const LinearGradient(colors: [Color(0xFF6E9A5C), Color(0xFF4F7A40)]),
                leading: const PulseDot(color: Colors.white, size: 12),
                title:
                    pickupDay.arrived ? 'En ${pickupDay.pickup!.name}' : 'Rumbo a ${pickupDay.pickup!.name}',
                subtitle: pickupDay.arrived
                    ? 'Ya les avisamos que llegaste'
                    : '${info.viewers.length} clientes ven por dónde vas',
                light: true,
                action: IntrinsicWidth(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!pickupDay.arrived)
                        FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: Colors.white, foregroundColor: Pan.cacao),
                          onPressed: _busy ? null : () => _arrived(pickupDay),
                          child: const Text('Ya llegué'),
                        ),
                      _GhostButton(label: 'Terminar', onPressed: _busy ? null : _stop),
                    ],
                  ),
                ),
              );
            } else if (_tracker.running) {
              child = _box(
                key: const ValueKey('repartiendo'),
                gradient: const LinearGradient(colors: [Color(0xFF6E9A5C), Color(0xFF4F7A40)]),
                leading: const PulseDot(color: Colors.white, size: 12),
                title: 'Repartiendo',
                subtitle: '${info.viewers.length} clientes ven por dónde vas'
                    '${info.updatedAt != null ? ' · ubicación ${agoLabel(info.updatedAt, DateTime.now())}' : ''}',
                light: true,
                action: _GhostButton(
                  label: 'Terminar',
                  onPressed: _busy ? null : _stop,
                ),
              );
            } else if (info.active && !_busy) {
              // La app se cerró a media ruta: el reparto quedó abierto.
              // (Mientras arranca el reparto no se muestra, para no parpadear.)
              child = _box(
                key: const ValueKey('abierto'),
                color: const Color(0xFFFFF1CF),
                leading: const Icon(Icons.pause_circle_rounded, size: 34, color: Pan.caramelo),
                title: 'El reparto quedó abierto',
                subtitle: 'Tus clientes no ven tu ubicación ahorita.',
                // IntrinsicWidth: dentro de un Row el ancho no tiene límite y
                // "stretch" sin él aplastaba el texto a una letra por renglón.
                action: IntrinsicWidth(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton(
                        onPressed: _busy ? null : () => _start(resume: true),
                        child: const Text('Seguir'),
                      ),
                      TextButton(onPressed: _busy ? null : _stop, child: const Text('Terminar')),
                    ],
                  ),
                ),
              );
            } else {
              child = Padding(
                key: const ValueKey('empezar'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Pressable(
                  onTap: _busy ? null : _start,
                  haptic: true,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                    decoration: BoxDecoration(
                      gradient: Pan.gradienteCaramelo,
                      borderRadius: BorderRadius.circular(Pan.radio),
                      boxShadow: const [
                        BoxShadow(color: Color(0x40A85F06), blurRadius: 16, offset: Offset(0, 8)),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                          ),
                          child: _busy
                              ? const Padding(
                                  padding: EdgeInsets.all(13),
                                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                                )
                              : const Icon(Icons.delivery_dining_rounded, color: Colors.white, size: 28),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Empezar a repartir',
                                  style: TextStyle(
                                      fontFamily: 'Fraunces',
                                      fontWeight: FontWeight.w700,
                                      fontSize: 19,
                                      color: Colors.white)),
                              Text('Tus clientes verán por dónde vas',
                                  style: TextStyle(color: Color(0xFFFBE3BE), fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                        const Icon(Icons.arrow_forward_rounded, color: Colors.white),
                      ],
                    ),
                  ),
                ),
              );
            }
            return AnimatedSwitcher(
              duration: Motion.of(context, Motion.medio),
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SizeTransition(sizeFactor: a, alignment: Alignment.topCenter, child: c),
              ),
              child: child,
            );
          },
        ),
      ),
    );
  }

  Widget _box({
    required Key key,
    Color? color,
    Gradient? gradient,
    required Widget leading,
    required String title,
    required String subtitle,
    required Widget action,
    bool light = false,
  }) {
    final theme = Theme.of(context);
    final fg = light ? Colors.white : Pan.cacao;
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: PanCard(
        margin: EdgeInsets.zero,
        color: color,
        gradient: gradient,
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            SizedBox(width: 40, child: Center(child: leading)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleLarge!.copyWith(color: fg, fontSize: 19)),
                  Text(subtitle,
                      style: theme.textTheme.bodySmall!
                          .copyWith(color: light ? const Color(0xFFE5F0DD) : Pan.canela)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            action,
          ],
        ),
      ),
    );
  }
}

class _GhostButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const _GhostButton({required this.label, this.onPressed});

  @override
  Widget build(BuildContext context) => OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          side: const BorderSide(color: Color(0xAAFFFFFF), width: 1.4),
        ),
        child: Text(label),
      );
}
