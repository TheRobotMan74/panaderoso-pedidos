import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/flavors.dart' show itemsLabel;
import '../../logic/manual_orders.dart' show manualOverQuota;
import '../../logic/move_order.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../status_chip.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_calendar.dart';
import 'manual_order_page.dart' show ManualTag;
import 'order_day_picker.dart' show OrderSlotPicker, OverQuotaNote, orderDayChipLabel;

/// Abre "Cambiar fecha" para un pedido.
Future<void> openMoveOrder(BuildContext context, BakeryOrder order) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => MoveOrderPage(order: order)));

/// "Cambiar fecha": pasa UN pedido a otro día y horario (ver logic/move_order.dart).
/// Sirve aunque ya esté entregado (por ejemplo, el cliente pidió para el sábado
/// algo que ya le llevaste el martes) y a cualquier fecha: un día que ya pasó,
/// uno cerrado o uno sin reparto. El cupo de los dos días se recalcula solo.
class MoveOrderPage extends StatefulWidget {
  final BakeryOrder order;
  const MoveOrderPage({super.key, required this.order});

  @override
  State<MoveOrderPage> createState() => _MoveOrderPageState();
}

class _MoveOrderPageState extends State<MoveOrderPage> {
  static const _daysBack = 45;
  static const _daysAhead = 30;

  late final BakeryOrder _o = widget.order;
  late String _day = _o.deliveryDate;
  late String _slot = _o.slot;
  late int _slotMinutes = _o.slotMinutes;
  late bool _notify = moveCanNotify(_o);
  bool _busy = false;

  List<DeliveryDay> _days = const [];
  Map<String, DayStock> _stocks = const {};
  List<Product> _products = const [];
  final _subs = <StreamSubscription<Object?>>[];

  String get _today => dateKey(DateTime.now());

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final from = dateKey(DateTime(now.year, now.month, now.day - _daysBack));
    _subs
      ..add(Repo.instance.deliveryDays(fromDate: from).listen((l) {
        if (mounted) setState(() => _days = l);
      }, onError: (_) {}))
      ..add(Repo.instance.dayStocks(fromDate: from).listen((m) {
        if (mounted) setState(() => _stocks = m);
      }, onError: (_) {}))
      ..add(Repo.instance.products().listen((l) {
        if (mounted) setState(() => _products = l);
      }, onError: (_) {}));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  DeliveryDay? _dayOf(String id) => _days.where((d) => d.date == id).firstOrNull;

  void _setDay(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      _day = id;
      final d = _dayOf(id);
      if (id == _o.deliveryDate) {
        _slot = _o.slot;
        _slotMinutes = _o.slotMinutes;
      } else {
        _slot = moveDefaultSlot(_o, d);
        _slotMinutes = d?.slotMinutes ?? _o.slotMinutes;
      }
    });
  }

  /// Tocó una fecha en el calendario: va a su reparto (si hubo varios ese día, al
  /// que ya tenía o al primero; se cambia con los botones de abajo) o, si ese día
  /// no hubo reparto, a la fecha sola.
  void _pickDate(String date) {
    final same = _repartosOf(date);
    if (same.isEmpty) return _setDay(date);
    if (same.any((d) => d.date == _o.deliveryDate)) return _setDay(_o.deliveryDate);
    _setDay(same.first.date);
  }

  List<DeliveryDay> _repartosOf(String date) => _days.where((d) => d.day == date).toList()..sort(compareDays);

  /// "el martes 8 de diciembre, de 9:00 a 10:00" (o "como a las 12:00" si ese día no hubo reparto).
  String _when({bool withPlace = false}) {
    final day = _dayOf(_day);
    final hour = day == null || day.slots.isEmpty
        ? 'como a las ${clockLabel(slotMinute(_slot))}'
        : 'de ${slotLabel(_slot, minutes: _slotMinutes)}';
    final place = withPlace && _o.isPickup ? ' en ${_o.pickupName}' : '';
    return 'el ${dayLabel(_day)}, $hour$place';
  }

  Future<void> _save() async {
    if (_busy || moveIsSame(_o, to: _day, slot: _slot, slotMinutes: _slotMinutes)) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final changes = moveOrderChanges(_o, to: _day, slot: _slot, slotMinutes: _slotMinutes);
    final saved = Repo.instance.moveOrder(_o.id, changes);
    var done = 'Pedido de ${_o.customerName} pasado al ${dayLabel(_day)} ✓';
    var online = true;
    try {
      await saved.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      // Sin señal: ya quedó en el celular y se sube solo en cuanto haya internet.
      online = false;
      unawaited(saved.catchError((Object e) => debugPrint('Cambiar fecha: $e')));
      done = 'Se guardó en tu celular. Se sube solo en cuanto haya señal.';
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('No se pudo cambiar. Intenta de nuevo. ($e)')));
      return;
    }
    if (_notify && moveCanNotify(_o) && online) {
      // El aviso es extra: si no sale, el pedido ya quedó cambiado.
      unawaited(Repo.instance
          .sendOwnerMessage(
            '🗓️ Cambiamos tu entrega: tu pedido ahora llega ${_when(withPlace: true)}. ¡Gracias!',
            customerIds: [_o.customerId],
          )
          .then<void>((_) {}, onError: (Object e) => debugPrint('Aviso de cambio de fecha: $e')));
      done = '$done Le avisamos.';
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = _o;
    final day = _dayOf(_day);
    final same = moveIsSame(o, to: _day, slot: _slot, slotMinutes: _slotMinutes);
    // El cupo solo importa para lo que todavía se va a hornear.
    final over = day == null || _products.isEmpty || dayDateOf(_day).compareTo(_today) < 0
        ? const <(String, int)>[]
        : manualOverQuota(
            day: day,
            stock: _stocks[_day],
            items: o.items,
            // Si se queda en el mismo reparto, sus panes ya cuentan en el cupo.
            previous: o.deliveryDate == _day ? o.items : const [],
            products: _products,
          );
    final placeNote = same ? null : movePlaceNote(o, day);
    final short = orderDayChipLabel(_day, _days);
    final now = DateTime.now();
    final sameDay = _repartosOf(dayDateOf(_day));
    return Scaffold(
      appBar: AppBar(title: const Text('Cambiar fecha')),
      body: ReadableList(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        builder: (context, pad) => ListView(
          padding: pad,
          children: [
            PanCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(o.customerName, style: theme.textTheme.titleMedium)),
                      if (o.manual) ...[const ManualTag(), const SizedBox(width: 6)],
                      StatusChip(status: o.status),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Ahorita: ${dayTitle(o.deliveryDate, _days)}, ${slotLabel(o.slot, minutes: o.slotMinutes)}',
                    style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${itemsLabel(o.items)} · ${money(o.total)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (!o.isPending)
              _Note(
                icon: Icons.inventory_2_rounded,
                text: 'Ya está entregado: solo se corrige la fecha para que el Historial, tus Ventas y '
                    'la Demanda queden bien. No se le avisa a nadie.',
              ),
            const SectionTitle('¿A qué día lo pasas?'),
            DayCalendar(
              first: DateTime(now.year, now.month, now.day - _daysBack),
              last: DateTime(now.year, now.month, now.day + _daysAhead),
              initialMonth: parseDateKey(dayDateOf(_day)),
              picked: {dayDateOf(_day)},
              repartos: {for (final d in _days) d.day: _repartosOf(d.day).length},
              legend: 'Hubo o hay reparto',
              onToggle: _pickDate,
            ),
            // Si ese día hubo más de un reparto, cuál.
            if (sameDay.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in sameDay)
                      ChoiceChip(
                        label: Text(repartoShort(d)),
                        selected: d.date == _day,
                        onSelected: (_) => _setDay(d.date),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            Text(
              day == null
                  ? '${capitalize(dayLabel(_day))} · sin reparto abierto en la app'
                  : dayTitle(_day, _days),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            OrderSlotPicker(
              day: day,
              slot: _slot,
              minutes: _slotMinutes,
              onPick: (s) => setState(() => _slot = s),
            ),
            if (over.isNotEmpty) OverQuotaNote(over: over, still: 'Se cambia igual'),
            if (placeNote != null) _Note(icon: Icons.location_on_rounded, text: placeNote),
            if (moveCanNotify(o))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Avisarle a ${o.customerName}'),
                subtitle: Text(_notify
                    ? 'Le llega una notificación con el día y la hora nuevos'
                    : 'No le llega nada (en su app sí ve la fecha nueva)'),
                value: _notify,
                onChanged: (v) => setState(() => _notify = v),
              )
            else if (o.isPending && o.manual)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('Lo anotaste a mano: no tiene la app, no le llega aviso.',
                    style: theme.textTheme.bodySmall),
              ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: MaxWidth(
            maxWidth: Ancho.lectura,
            child: HoneyButton(
              icon: Icons.edit_calendar_rounded,
              label: same ? 'Elige el día nuevo' : 'Pasar a $short · ${clockLabel(slotMinute(_slot))}',
              busy: _busy,
              onPressed: same ? null : _save,
            ),
          ),
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Note({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => PanCard(
        color: Pan.cieloClaro,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Pan.cielo),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
          ],
        ),
      );
}
