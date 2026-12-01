import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/flavors.dart';
import '../../logic/manual_orders.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../location_picker_page.dart';
import '../market/market_stock_page.dart' show CountStepper;
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';

/// Abre la pantalla para anotar (o cambiar) un pedido a mano.
Future<void> openManualOrder(BuildContext context, {BakeryOrder? editing}) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => ManualOrderPage(editing: editing)));

/// "Pedido sin app": anotar a mano un pedido de alguien que te pidió por
/// WhatsApp o en persona y no tiene la app. Cuenta en el Historial, la Demanda
/// y el cupo como cualquier pedido, pero no le llegan avisos ni suma a la
/// tarjeta de lealtad (ver logic/manual_orders.dart).
///
/// Se puede anotar para un día que ya pasó, para hoy (aunque ya hayas salido a
/// repartir) o para uno que viene, haya o no reparto abierto ese día.
class ManualOrderPage extends StatefulWidget {
  /// Pedido a mano que se va a cambiar (null = uno nuevo).
  final BakeryOrder? editing;
  const ManualOrderPage({super.key, this.editing});

  @override
  State<ManualOrderPage> createState() => _ManualOrderPageState();
}

/// Un pan para elegir: del catálogo, o uno que ya iba en el pedido y ya no está.
class _Row {
  final String id;
  final String name;
  final double price;
  final String? imageUrl;
  final List<String> flavors;
  final String? note;
  const _Row(this.id, this.name, this.price, this.imageUrl, this.flavors, {this.note});
}

class _ManualOrderPageState extends State<ManualOrderPage> {
  /// Desde cuántos días atrás se ofrecen los repartos (y fechas) para anotar.
  static const _daysBack = 45;
  static const _daysAhead = 30;

  late final BakeryOrder? _e = widget.editing;
  late final _name = TextEditingController(text: _e?.customerName ?? '');
  late final _phone = TextEditingController(text: _e?.phone ?? '');
  late final _address = TextEditingController(text: _e?.isPickup == true ? '' : _e?.address ?? '');
  late final _addressNotes = TextEditingController(text: _e?.isPickup == true ? '' : _e?.addressNotes ?? '');
  late final _notes = TextEditingController(text: _e?.notes ?? '');
  late final _shipping = TextEditingController(
    text: (_e?.shippingFee ?? 0) > 0 ? '${_e!.shippingFee}' : '',
  );
  late double? _lat = _e?.isPickup == true ? null : _e?.lat;
  late double? _lng = _e?.isPickup == true ? null : _e?.lng;

  final _qty = <String, int>{};
  final _flavorQty = <String, Map<String, int>>{};
  final _price = <String, double>{};

  late String _day = _e?.deliveryDate ?? dateKey(DateTime.now());
  late String _slot = _e?.slot ?? '';
  late int _slotMinutes = _e?.slotMinutes ?? 60;
  late PaymentMethod _payment = _e?.paymentMethod ?? PaymentMethod.efectivo;
  late bool _paid = _e == null
      ? false
      : (_e.paymentMethod == PaymentMethod.efectivo ? _e.cashCollected : _e.paymentVerified);
  late bool _delivered = _e == null ? true : _e.status == OrderStatus.entregado;

  /// Si ya le moviste a "¿Ya se lo entregaste?" (si no, cambia solo con el día).
  bool _deliveredTouched = false;

  /// Si ya se eligió el día a propósito (si no, se propone el reparto de hoy).
  late bool _dayChosen = _e != null;
  bool _busy = false;

  List<Product>? _products;
  List<DeliveryDay> _days = const [];
  Map<String, DayStock> _stocks = const {};
  List<ManualCustomer> _known = const [];
  final _subs = <StreamSubscription<Object?>>[];

  bool get _editing => _e != null;

  String get _today => dateKey(DateTime.now());

  @override
  void initState() {
    super.initState();
    for (final it in _e?.items ?? const <OrderItem>[]) {
      if (it.isGift) continue;
      _price[it.productId] = it.price;
      if (it.flavors != null && it.flavors!.isNotEmpty) {
        final m = _flavorQty[it.productId] ??= {};
        for (final f in it.flavors!.entries) {
          m[f.key] = (m[f.key] ?? 0) + f.value;
        }
      } else {
        _qty[it.productId] = (_qty[it.productId] ?? 0) + it.qty;
      }
    }
    final now = DateTime.now();
    final from = dateKey(DateTime(now.year, now.month, now.day - _daysBack));
    _subs
      ..add(Repo.instance.products().listen((l) {
        if (mounted) setState(() => _products = l);
      }, onError: (_) {
        if (mounted) setState(() => _products = const []);
      }))
      ..add(Repo.instance.deliveryDays(fromDate: from).listen((l) {
        if (!mounted) return;
        setState(() {
          _days = l;
          if (!_dayChosen) _pickDefaultDay();
          if (_slot.isEmpty) _slot = manualDefaultSlot(_dayOf(_day), date: _day, now: DateTime.now());
        });
      }, onError: (_) {}))
      ..add(Repo.instance.dayStocks(fromDate: from).listen((m) {
        if (mounted) setState(() => _stocks = m);
      }, onError: (_) {}))
      ..add(Repo.instance.manualOrders().listen((l) {
        if (mounted) setState(() => _known = manualCustomers(l));
      }, onError: (_) {}));
    if (_slot.isEmpty) _slot = manualDefaultSlot(null, date: _day, now: now);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    for (final c in [_name, _phone, _address, _addressNotes, _notes, _shipping]) {
      c.dispose();
    }
    super.dispose();
  }

  DeliveryDay? _dayOf(String id) => _days.where((d) => d.date == id).firstOrNull;

  /// Hoy: el reparto de hoy que ya empezó (o el primero); sin reparto, la fecha de hoy.
  void _pickDefaultDay() {
    final today = _days.where((d) => d.day == _today).toList()..sort(compareDays);
    if (today.isEmpty) {
      _day = _today;
      return;
    }
    final now = DateTime.now();
    final nowMin = now.hour * 60 + now.minute;
    _day = today.lastWhere((d) => dayStartMinute(d) <= nowMin, orElse: () => today.first).date;
    _slot = manualDefaultSlot(_dayOf(_day), date: _day, now: now);
    _slotMinutes = _dayOf(_day)?.slotMinutes ?? 60;
  }

  void _setDay(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      _day = id;
      _dayChosen = true;
      final d = _dayOf(id);
      _slot = manualDefaultSlot(d, date: id, now: DateTime.now());
      _slotMinutes = d?.slotMinutes ?? 60;
      // Un día que ya pasó (o hoy) casi siempre ya se entregó; uno que viene, todavía no.
      if (!_deliveredTouched) _delivered = dayDateOf(id).compareTo(_today) <= 0;
    });
  }

  List<_Row> _rows() {
    final products = [...?_products]..sort((a, b) {
        if (a.available != b.available) return a.available ? -1 : 1;
        return a.sortOrder.compareTo(b.sortOrder);
      });
    final rows = <_Row>[];
    final seen = <String>{};
    for (final p in products) {
      seen.add(p.id);
      final extra = _flavorQty[p.id]?.keys.where((f) => matchFlavor(p.flavors, f) == null) ?? const [];
      rows.add(_Row(p.id, p.name, p.price, p.imageUrl, [...p.flavors, ...extra],
          note: p.available ? null : 'No está en el menú ahorita'));
    }
    // Panes que ya iban en el pedido pero ya no están en el catálogo.
    for (final it in _e?.items ?? const <OrderItem>[]) {
      if (it.isGift || !seen.add(it.productId)) continue;
      rows.add(_Row(it.productId, it.name, it.price, null, it.flavors?.keys.toList() ?? const [],
          note: 'Ya no está en el catálogo'));
    }
    return rows;
  }

  int _of(String id, String flavor) => flavor.isEmpty ? (_qty[id] ?? 0) : (_flavorQty[id]?[flavor] ?? 0);

  void _set(String id, String flavor, int v) {
    final n = v.clamp(0, manualMaxQty);
    setState(() {
      if (flavor.isEmpty) {
        _qty[id] = n;
      } else {
        (_flavorQty[id] ??= {})[flavor] = n;
      }
    });
  }

  List<OrderItem> _items(List<_Row> rows) => cleanManualItems([
        for (final r in rows)
          OrderItem(
            productId: r.id,
            name: r.name,
            price: _price[r.id] ?? r.price,
            qty: r.flavors.isEmpty ? (_qty[r.id] ?? 0) : 0,
            flavors: r.flavors.isEmpty ? null : {for (final f in r.flavors) f: _flavorQty[r.id]?[f] ?? 0},
          ),
      ]);

  int get _shippingFee => int.tryParse(_shipping.text.trim()) ?? 0;

  Future<void> _editPrice(_Row r) async {
    final c = TextEditingController(text: (_price[r.id] ?? r.price).toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Precio de ${r.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Solo para este pedido (por ejemplo, precio de mayoreo). En la app sigue a ${money(r.price)}.',
                style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(prefixText: r'$ '),
              onSubmitted: (s) => Navigator.pop(ctx, double.tryParse(s.replaceAll(',', '.'))),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, double.tryParse(c.text.replaceAll(',', '.'))),
            child: const Text('Listo'),
          ),
        ],
      ),
    );
    if (v == null || v < 0 || !mounted) return;
    setState(() => _price[r.id] = v);
  }

  /// Elegir otra fecha (de [_daysBack] días atrás a [_daysAhead] adelante).
  Future<void> _pickOtherDate() async {
    final now = DateTime.now();
    final dates = [
      for (var i = -_daysAhead; i <= _daysBack; i++) dateKey(DateTime(now.year, now.month, now.day - i)),
    ];
    final withReparto = {for (final d in _days) d.day};
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.7,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text('¿Qué día fue (o va a ser)?', style: theme.textTheme.titleLarge),
              ),
              Expanded(
                child: ListView.builder(
                  // Empieza con hoy arriba (los días que vienen quedan hacia arriba).
                  controller: ScrollController(initialScrollOffset: (_daysAhead - 2) * 56.0),
                  itemExtent: 56,
                  itemCount: dates.length,
                  itemBuilder: (ctx, i) {
                    final d = dates[i];
                    final selected = dayDateOf(_day) == d;
                    return ListTile(
                      selected: selected,
                      selectedTileColor: Pan.mielClara,
                      title: Text(
                        '${_relative(d) ?? ''}${_relative(d) == null ? '' : ' · '}${capitalize(dayLabel(d))}',
                        style: theme.textTheme.titleSmall,
                      ),
                      trailing: withReparto.contains(d)
                          ? Text(d.compareTo(_today) < 0 ? 'Hubo reparto' : 'Hay reparto',
                              style: theme.textTheme.bodySmall!.copyWith(color: Pan.caramelo))
                          : null,
                      onTap: () => Navigator.pop(ctx, d),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    // Si ese día hubo reparto, va al primero de ese día (se cambia abajo si hubo varios).
    final same = _days.where((d) => d.day == picked).toList()..sort(compareDays);
    _setDay(same.isEmpty ? picked : same.first.date);
  }

  /// "Hoy", "Ayer", "Mañana" o null.
  String? _relative(String date) {
    final now = DateTime.now();
    if (date == dateKey(now)) return 'Hoy';
    if (date == dateKey(DateTime(now.year, now.month, now.day - 1))) return 'Ayer';
    if (date == dateKey(DateTime(now.year, now.month, now.day + 1))) return 'Mañana';
    return null;
  }

  /// "Hoy", "Ayer", "Mañana" o "sáb 29 nov", y la hora y el lugar si ese día hubo varios repartos.
  String _chipLabel(String id) {
    final date = dayDateOf(id);
    final base = _relative(date) ?? DateFormat('EEE d MMM', 'es_MX').format(parseDateKey(date)).replaceAll('.', '');
    final tag = repartoTag(id, _days);
    return tag == null ? base : '$base · $tag';
  }

  Future<void> _pickPlace() async {
    final r = await Navigator.of(context).push<PickedLocation>(MaterialPageRoute(
      builder: (_) => LocationPickerPage(
        lat: _lat,
        lng: _lng,
        title: '¿Dónde se lo entregas?',
        confirmLabel: 'Aquí es',
      ),
    ));
    if (r == null || !mounted) return;
    setState(() {
      _lat = r.lat;
      _lng = r.lng;
      if (_address.text.trim().isEmpty) _address.text = r.address;
    });
  }

  void _useKnown(ManualCustomer c) {
    HapticFeedback.selectionClick();
    setState(() {
      _name.text = c.name;
      if (_phone.text.trim().isEmpty) _phone.text = c.phone;
      if (_address.text.trim().isEmpty) {
        _address.text = c.address;
        _addressNotes.text = c.addressNotes;
        _lat = c.lat;
        _lng = c.lng;
      }
    });
  }

  Future<void> _save(List<_Row> rows) async {
    final name = _name.text.trim();
    final items = _items(rows);
    if (name.isEmpty || items.isEmpty || _busy) return;
    final day = _dayOf(_day);
    final data = manualOrderData(
      name: name,
      phone: _phone.text,
      address: _address.text,
      addressNotes: _addressNotes.text,
      lat: _lat,
      lng: _lng,
      items: items,
      deliveryDate: _day,
      slot: _slot,
      slotMinutes: _slotMinutes,
      payment: _payment,
      paid: _paid,
      delivered: _delivered,
      previous: _e?.status,
      shippingFee: _shippingFee,
      notes: _notes.text,
      pickup: day?.pickup,
    );
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final (_, saved) = Repo.instance.saveManualOrder(data, id: _e?.id);
    String done = _editing ? 'Pedido de $name cambiado ✓' : 'Pedido de $name guardado ✓';
    try {
      await saved.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      // Sin señal: ya quedó en el celular y se sube solo en cuanto haya internet.
      unawaited(saved.catchError((Object e) => debugPrint('Pedido a mano: $e')));
      done = 'Se guardó en tu celular. Se sube solo en cuanto haya señal.';
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      final rules = '$e'.contains('permission-denied') || '$e'.contains('PERMISSION_DENIED');
      messenger.showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(rules
            ? 'Todavía no se puede guardar: falta publicar las reglas nuevas en Firebase (el comando de deploy).'
            : 'No se pudo guardar. Intenta de nuevo. ($e)'),
      ));
      return;
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(done)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final products = _products;
    final rows = products == null ? null : _rows();
    final items = rows == null ? const <OrderItem>[] : _items(rows);
    final pieces = items.fold(0, (s, i) => s + i.qty);
    final total = items.fold(0.0, (s, i) => s + i.total) + (_shippingFee > 0 ? _shippingFee : 0);
    final name = _name.text.trim();
    final day = _dayOf(_day);
    final over = day == null || products == null
        ? const <(String, int)>[]
        : manualOverQuota(
            day: day,
            stock: _stocks[_day],
            items: items,
            // Si se está cambiando en el mismo reparto, sus panes ya cuentan en el cupo.
            previous: _e != null && _e.deliveryDate == _day && _e.status != OrderStatus.cancelado
                ? _e.items
                : const [],
            products: products,
          );
    final String label;
    if (pieces == 0) {
      label = 'Pon qué panes fueron';
    } else if (name.isEmpty) {
      label = 'Escribe su nombre';
    } else {
      label = '${_editing ? 'Guardar cambios' : 'Guardar'} · $pieces ${pieces == 1 ? 'pieza' : 'piezas'} · '
          '${money(total)}';
    }
    return Scaffold(
      appBar: AppBar(title: Text(_editing ? 'Cambiar pedido' : 'Pedido sin app')),
      body: rows == null
          ? const SkeletonList(count: 4, withImage: true)
          : ReadableList(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              builder: (context, pad) => ListView(
                padding: pad,
                children: [
                  if (!_editing)
                    Text(
                      'Para alguien que te pidió por WhatsApp o en persona y no tiene la app. '
                      'Cuenta en el Historial, la Demanda y el cupo del día. '
                      'No le llegan avisos ni suma a la tarjeta de lealtad.',
                      style: theme.textTheme.bodyMedium!.copyWith(color: Pan.canela),
                    ),
                  const SectionTitle('¿Quién?'),
                  TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    maxLength: manualNameMax,
                    decoration: const InputDecoration(
                      labelText: 'Nombre',
                      hintText: 'Sra. Lupe (vecina de la 5)',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                      counterText: '',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  _KnownChips(
                    known: _known,
                    typed: _name.text,
                    onPick: _useKnown,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Teléfono (opcional)',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                  const SectionTitle('¿Qué día?'),
                  _DayChips(
                    days: _days,
                    selected: _day,
                    today: _today,
                    label: _chipLabel,
                    onPick: _setDay,
                    onOther: _pickOtherDate,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    day == null
                        ? '${capitalize(dayLabel(_day))} · sin reparto abierto en la app'
                        : dayTitle(_day, _days),
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  _SlotPicker(
                    day: day,
                    slot: _slot,
                    minutes: _slotMinutes,
                    onPick: (s) => setState(() => _slot = s),
                  ),
                  const SectionTitle('¿Qué panes?'),
                  for (final (i, r) in rows.indexed)
                    FadeSlideIn(
                      index: i,
                      child: _BreadCard(
                        row: r,
                        price: _price[r.id] ?? r.price,
                        valueOf: (f) => _of(r.id, f),
                        onChanged: (f, v) => _set(r.id, f, v),
                        onPrice: () => _editPrice(r),
                      ),
                    ),
                  if (over.isNotEmpty) _OverQuotaNote(over: over),
                  const SectionTitle('¿Cómo pagó?'),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<PaymentMethod>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: PaymentMethod.efectivo,
                          icon: Icon(Icons.payments_rounded),
                          label: Text('Efectivo'),
                        ),
                        ButtonSegment(
                          value: PaymentMethod.transferencia,
                          icon: Icon(Icons.account_balance_rounded),
                          label: Text('Transferencia'),
                        ),
                      ],
                      selected: {_payment},
                      onSelectionChanged: (s) => setState(() => _payment = s.first),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ya me pagó'),
                    subtitle: Text(_paid
                        ? 'Cuenta como cobrado en el Historial'
                        : 'Sale como "sin marcar como cobrado" hasta que le piques "Ya me pagó"'),
                    value: _paid,
                    onChanged: (v) => setState(() => _paid = v),
                  ),
                  TextField(
                    controller: _shipping,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                    decoration: const InputDecoration(
                      labelText: 'Envío que le cobraste (opcional)',
                      prefixText: r'$ ',
                      prefixIcon: Icon(Icons.delivery_dining_rounded),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SectionTitle('Entrega'),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ya se lo entregué'),
                    subtitle: Text(_delivered
                        ? 'Se guarda como entregado'
                        : 'Sale en Pedidos y en la ruta del día, como los demás'),
                    value: _delivered,
                    onChanged: (v) => setState(() {
                      _delivered = v;
                      _deliveredTouched = true;
                    }),
                  ),
                  if (day?.pickup != null)
                    PanCard(
                      color: Pan.cieloClaro,
                      child: Row(
                        children: [
                          const Icon(Icons.location_on_rounded, color: Pan.cielo),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text('Se entrega en ${day!.pickup!.name}, como los demás pedidos de ese día.',
                                style: theme.textTheme.bodyMedium),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    TextField(
                      controller: _address,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Dirección (opcional)',
                        prefixIcon: Icon(Icons.place_outlined),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _addressNotes,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Referencias (opcional)',
                        hintText: 'Casa azul, portón negro',
                        prefixIcon: Icon(Icons.sticky_note_2_outlined),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _pickPlace,
                        icon: Icon(_lat == null ? Icons.map_rounded : Icons.check_circle_rounded),
                        label: Text(_lat == null
                            ? 'Marcar en el mapa (para la ruta)'
                            : 'Marcada en el mapa · cambiar'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  TextField(
                    controller: _notes,
                    textCapitalization: TextCapitalization.sentences,
                    maxLines: 2,
                    minLines: 1,
                    decoration: const InputDecoration(
                      labelText: 'Nota (opcional)',
                      prefixIcon: Icon(Icons.edit_note_rounded),
                    ),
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
              icon: Icons.check_rounded,
              label: label,
              busy: _busy,
              onPressed: rows == null || pieces == 0 || name.isEmpty ? null : () => _save(rows),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Ya te han pedido así": los nombres de pedidos a mano de antes, para llenar
/// su teléfono y su dirección con un toque.
class _KnownChips extends StatelessWidget {
  final List<ManualCustomer> known;
  final String typed;
  final ValueChanged<ManualCustomer> onPick;
  const _KnownChips({required this.known, required this.typed, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final t = typed.trim().toLowerCase();
    final list = [
      for (final c in known)
        if (c.name.toLowerCase() != t && (t.isEmpty || c.name.toLowerCase().contains(t))) c,
    ].take(6).toList();
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Ya te han pedido así:', style: Theme.of(context).textTheme.bodySmall),
          for (final c in list)
            ActionChip(
              avatar: const Icon(Icons.history_rounded, size: 16),
              label: Text(c.name),
              onPressed: () => onPick(c),
            ),
        ],
      ),
    );
  }
}

/// Repartos recientes y los que vienen (más "Otro día…").
class _DayChips extends StatelessWidget {
  final List<DeliveryDay> days;
  final String selected;
  final String today;
  final String Function(String id) label;
  final ValueChanged<String> onPick;
  final VoidCallback onOther;
  const _DayChips({
    required this.days,
    required this.selected,
    required this.today,
    required this.label,
    required this.onPick,
    required this.onOther,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekAgo = dateKey(DateTime(now.year, now.month, now.day - 7));
    // La última semana y lo que viene, más hoy aunque no haya reparto.
    final ids = <String>{
      for (final d in [...days]..sort(compareDays))
        if (d.day.compareTo(weekAgo) >= 0) d.date,
    };
    if (!days.any((d) => d.day == today)) ids.add(today);
    ids.add(selected);
    final sorted = ids.toList()..sort((a, b) => compareDayIds(a, b, {for (final d in days) d.date: d}));
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final id in sorted)
          ChoiceChip(
            label: Text(label(id)),
            selected: id == selected,
            onSelected: (_) => onPick(id),
          ),
        ActionChip(
          avatar: const Icon(Icons.calendar_today_rounded, size: 16),
          label: const Text('Otro día…'),
          onPressed: onOther,
        ),
      ],
    );
  }
}

/// Horario: los del reparto, o si ese día no hubo reparto, una hora aproximada.
class _SlotPicker extends StatelessWidget {
  final DeliveryDay? day;
  final String slot;
  final int minutes;
  final ValueChanged<String> onPick;
  const _SlotPicker({required this.day, required this.slot, required this.minutes, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final slots = [...?day?.slots]..sort((a, b) => slotMinute(a).compareTo(slotMinute(b)));
    // El horario que ya traía, aunque ese reparto ya no lo tenga.
    if (slots.isNotEmpty && slot.isNotEmpty && !slots.contains(slot)) slots.add(slot);
    if (slots.isNotEmpty) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final s in slots)
            ChoiceChip(
              avatar: const Icon(Icons.schedule_rounded, size: 16),
              showCheckmark: false,
              label: Text(slotLabel(s, minutes: day?.slotMinutes ?? minutes)),
              selected: s == slot,
              onSelected: (_) => onPick(s),
            ),
        ],
      );
    }
    final current = slot.isEmpty ? 12 * 60 : slotMinute(slot);
    final choices = {...dayTimeChoices, current}.toList()..sort();
    return Row(
      children: [
        const Icon(Icons.schedule_rounded, size: 18, color: Pan.canela),
        const SizedBox(width: 8),
        const Expanded(child: Text('Hora (más o menos)')),
        DropdownButton<int>(
          value: current,
          menuMaxHeight: 320,
          items: [for (final m in choices) DropdownMenuItem(value: m, child: Text(clockLabel(m)))],
          onChanged: (v) => onPick(slotKey(v!)),
        ),
      ],
    );
  }
}

/// Ojo: con este pedido se pasa el cupo del día (se anota igual).
class _OverQuotaNote extends StatelessWidget {
  final List<(String, int)> over;
  const _OverQuotaNote({required this.over});

  @override
  Widget build(BuildContext context) {
    final what = over.map((e) => '${e.$1} por ${e.$2}').join(', ');
    return PanCard(
      color: const Color(0xFFFBE6E1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: Pan.terracota),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Con este pedido te pasas del cupo de $what. Se guarda igual; '
              'a los clientes de la app les va a salir que ya no hay.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _BreadCard extends StatelessWidget {
  final _Row row;
  final double price;
  final int Function(String flavor) valueOf;
  final void Function(String flavor, int value) onChanged;
  final VoidCallback onPrice;
  const _BreadCard({
    required this.row,
    required this.price,
    required this.valueOf,
    required this.onChanged,
    required this.onPrice,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final flavored = row.flavors.isNotEmpty;
    final total = flavored ? row.flavors.fold(0, (s, f) => s + valueOf(f)) : valueOf('');
    return PanCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      color: total > 0 ? const Color(0xFFFFF8E6) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ProductImage(url: row.imageUrl, name: row.name, size: 54, radius: 14),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row.name, style: theme.textTheme.titleMedium),
                    if (row.note != null) Text(row.note!, style: theme.textTheme.bodySmall),
                    InkWell(
                      onTap: onPrice,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(money(price), style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo)),
                            const SizedBox(width: 4),
                            const Icon(Icons.edit_note_rounded, size: 15, color: Pan.canela),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (flavored)
                AnimatedCount(
                  '$total',
                  style: theme.textTheme.headlineSmall!.copyWith(color: total > 0 ? Pan.tostado : Pan.canela),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (!flavored)
            CountStepper(value: valueOf(''), onChanged: (v) => onChanged('', v))
          else
            for (final f in row.flavors)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    Text(flavorEmoji(f), style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(f, style: theme.textTheme.titleSmall)),
                    CountStepper(value: valueOf(f), compact: true, onChanged: (v) => onChanged(f, v)),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// Letrerito "Sin app" en los pedidos anotados a mano.
class ManualTag extends StatelessWidget {
  const ManualTag({super.key});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: 'Lo anotaste a mano: no tiene la app, no le llegan avisos',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: Pan.cieloClaro, borderRadius: BorderRadius.circular(10)),
          child: const Text(
            '✍️ Sin app',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Pan.cielo),
          ),
        ),
      );
}
