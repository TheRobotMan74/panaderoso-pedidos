import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/cart.dart';
import '../../logic/day_requests.dart';
import '../../logic/flavors.dart';
import '../../logic/schedule.dart';
import '../../logic/shipping.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../../services/update_gate.dart';
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../update_gate_widgets.dart';
import '../widgets.dart';
import 'addresses.dart';
import 'customer_home.dart' show QtyStepper;
import 'flavor_picker.dart';

/// "¿Ningún día te acomoda?": el cliente pide para un día que no está abierto y
/// deja todo listo (pan, a dónde, cómo paga). Si el dueño abre ese día, su pedido
/// se hace solo y le llega aviso; si no, le llega un aviso claro de que no habrá pan.
/// [cart] llega con lo que trae en el carrito (con sabores), si viene de "Tu pedido".
/// [editing] es uno que ya pidió y quiere cambiar; con [keepDate] en false se
/// llena todo menos el día (para pedir otro día lo mismo).
Future<void> showDayRequestSheet(BuildContext context, AppUser user,
    {Cart? cart, DayRequest? editing, bool keepDate = true}) async {
  final sent = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Pan.papel,
    builder: (_) => DayRequestSheet(user: user, fromCart: cart, editing: editing, keepDate: keepDate),
  );
  if (sent != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sent)));
  }
}

class DayRequestSheet extends StatefulWidget {
  final AppUser user;
  final Cart? fromCart;
  final DayRequest? editing;
  final bool keepDate;
  const DayRequestSheet({super.key, required this.user, this.fromCart, this.editing, this.keepDate = true});

  @override
  State<DayRequestSheet> createState() => _DayRequestSheetState();
}

class _DayRequestSheetState extends State<DayRequestSheet> {
  late final _dates = suggestableDates(DateTime.now());
  late final _days = Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now()));
  late final _points = Repo.instance.pickupPoints();
  late final _productsStream = Repo.instance.products(onlyAvailable: true);
  late final _config = Repo.instance.config();
  late final _mine = Repo.instance.myDayRequests(widget.user.uid);
  final _cart = Cart();
  final _note = TextEditingController();

  String? _date;
  String? _band;
  String _place = '';
  PaymentMethod _payment = PaymentMethod.transferencia;

  /// A dónde se entrega (de sus direcciones guardadas; empieza en la principal).
  late SavedAddress? _dest = widget.user.addresses.firstOrNull;

  /// El menú, para llenar el carrito al cambiar uno que ya pidió.
  List<Product> _products = const [];

  /// Uno que ya pidió y está cambiando: se llena cuando carga el menú.
  DayRequest? _pendingEdit;

  /// El que está cambiando: si le cambia el día, el de antes se quita (no quedan dos).
  DayRequest? _editingOld;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final from = widget.fromCart;
    if (from != null) _cart.copyFrom(from);
    _cart.addListener(_changed);
    if (widget.editing != null) _edit(widget.editing!, keepDate: widget.keepDate);
    UpdateGate.instance.check(maxAge: const Duration(minutes: 1));
  }

  @override
  void dispose() {
    _cart
      ..removeListener(_changed)
      ..dispose();
    _note.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Para cambiar uno que ya pidió: se llena con lo de antes.
  void _edit(DayRequest r, {bool keepDate = true}) => setState(() {
        _editingOld = r;
        _date = keepDate ? r.date : null;
        _band = r.band;
        _place = r.place;
        _note.text = r.note;
        final o = r.order;
        if (o != null) {
          _payment = o.payment;
          _dest = widget.user.addresses.where((a) => a.id == o.addressId).firstOrNull ?? _dest;
        }
        if (_products.isEmpty) {
          _pendingEdit = r;
        } else {
          _fillCart(r);
        }
      });

  void _fillCart(DayRequest r) {
    final o = r.order;
    if (o != null) {
      _cart.fillFrom(o.items, _products);
    } else {
      // De la versión de antes: solo traía nombres y piezas.
      _cart.clear();
      for (final (p, n) in requestProducts(r, _products)) {
        if (!p.hasFlavors) {
          _cart.setQty(p, n);
        } else if (p.flavors.length == 1) {
          _cart.setFlavorQty(p, p.flavors.first, n);
        }
      }
    }
  }

  Future<void> _chooseAddress() async {
    final a = await pickAddress(context, uid: widget.user.uid, selectedId: _dest?.id);
    if (a != null && mounted) setState(() => _dest = a);
  }

  Future<void> _send() async {
    final date = _date, band = _band;
    if (date == null || band == null || _cart.isEmpty) return;
    setState(() => _busy = true);
    final u = widget.user;
    final dest = _place.isEmpty ? _dest : null;
    try {
      final complete = await Repo.instance.sendDayRequest(DayRequest(
        id: DayRequest.idFor(u.uid, date),
        customerId: u.uid,
        customerName: u.name,
        date: date,
        band: band,
        place: _place,
        // Nombre → piezas, para que el dueño vea qué pan quieren.
        items: {for (final i in _cart.items) i.name: i.qty},
        note: cleanRequestNote(_note.text),
        order: DayRequestOrder(
          items: _cart.items,
          payment: _payment,
          addressId: dest?.id ?? '',
          address: _place.isNotEmpty ? '' : dest?.address ?? u.address,
          addressNotes: _place.isNotEmpty ? '' : dest?.notes ?? u.addressNotes,
          lat: _place.isNotEmpty ? null : (dest != null ? dest.lat : u.lat),
          lng: _place.isNotEmpty ? null : (dest != null ? dest.lng : u.lng),
        ),
      ));
      // Le cambió el día (o pidió otro día después de un "no"): el de antes ya no va.
      final old = _editingOld;
      if (old != null && old.date != date && old.state != DayRequestState.pedido) {
        await Repo.instance.deleteDayRequest(old.id).catchError((_) {});
      }
      if (mounted) {
        Navigator.pop(
          context,
          complete
              ? '¡Listo! 🐻 Si abrimos el ${dayLabel(date)}, tu pedido se hace solo y te avisamos.'
              : '¡Listo! 🐻 Si abrimos ese día te llega un aviso.',
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo mandar. Revisa tu internet e intenta de nuevo.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: StreamBuilder<List<DeliveryDay>>(
          stream: _days,
          builder: (context, daysSnap) => StreamBuilder<AppConfig>(
            stream: _config,
            builder: (context, cfgSnap) {
              final open = {
                for (final d in orderableDays(daysSnap.data ?? const [], DateTime.now())) d.day: d
              };
              final openDay = _date == null ? null : open[_date];
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Pide para otro día',
                        textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    Text(
                      '¿Ningún día te acomoda? Elige el día y tu pan. Si abrimos ese día, '
                      'tu pedido queda hecho solo y te avisamos.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SectionTitle('¿Qué día?', padding: EdgeInsets.fromLTRB(4, 16, 4, 8)),
                    SizedBox(
                      height: 92,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        itemCount: _dates.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, i) => _DateChip(
                          date: _dates[i],
                          selected: _dates[i] == _date,
                          open: open.containsKey(_dates[i]),
                          onTap: () => setState(() => _date = _dates[i]),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: Motion.of(context, Motion.medio),
                      curve: Motion.curva,
                      alignment: Alignment.topCenter,
                      child: openDay == null
                          ? const SizedBox(width: double.infinity)
                          : Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: _OpenDayNote(day: openDay),
                            ),
                    ),
                    const SectionTitle('¿A qué hora, más o menos?',
                        padding: EdgeInsets.fromLTRB(4, 18, 4, 8)),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final b in requestBands)
                          ChoiceChip(
                            selected: _band == b.key,
                            showCheckmark: false,
                            onSelected: (_) {
                              HapticFeedback.selectionClick();
                              setState(() => _band = b.key);
                            },
                            label: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(b.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                                Text(b.hours, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                      ],
                    ),
                    _placePicker(),
                    if (_place.isEmpty) _addressBox(),
                    const SectionTitle('¿Qué pan quieres?', padding: EdgeInsets.fromLTRB(4, 18, 4, 6)),
                    StreamBuilder<List<Product>>(
                      stream: _productsStream,
                      builder: (context, snap) {
                        final products = snap.data ?? const <Product>[];
                        _products = products;
                        if (_pendingEdit != null && products.isNotEmpty) {
                          final r = _pendingEdit!;
                          _pendingEdit = null;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _fillCart(r);
                          });
                        }
                        return Column(
                          children: [
                            for (final p in products) _ProductPick(product: p, cart: _cart),
                          ],
                        );
                      },
                    ),
                    const SectionTitle('¿Cómo vas a pagar?', padding: EdgeInsets.fromLTRB(4, 18, 4, 8)),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('🏦 Transferencia'),
                          selected: _payment == PaymentMethod.transferencia,
                          onSelected: (_) => setState(() => _payment = PaymentMethod.transferencia),
                        ),
                        ChoiceChip(
                          label: const Text('💵 Efectivo al recibir'),
                          selected: _payment == PaymentMethod.efectivo,
                          onSelected: (_) => setState(() => _payment = PaymentMethod.efectivo),
                        ),
                      ],
                    ),
                    if (_payment == PaymentMethod.transferencia)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                        child: Text(
                          'Transfieres hasta que tu pedido quede hecho. La captura la subes en Mis pedidos.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _note,
                      maxLength: requestNoteMaxChars,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Algo más (opcional)',
                        hintText: 'Ej. Para un desayuno en la oficina',
                      ),
                    ),
                    ..._summaryAndButton(cfgSnap.data),
                    _MyRequests(stream: _mine, openDates: open.keys.toSet(), onEdit: _edit),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _placePicker() => StreamBuilder<List<PickupPoint>>(
        stream: _points,
        builder: (context, snap) {
          final points = snap.data ?? const <PickupPoint>[];
          if (points.isEmpty && _place.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('¿Dónde?', padding: EdgeInsets.fromLTRB(4, 18, 4, 8)),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('🏠 A mi domicilio'),
                    selected: _place.isEmpty,
                    onSelected: (_) => setState(() => _place = ''),
                  ),
                  for (final name in {for (final p in points) p.name, if (_place.isNotEmpty) _place})
                    ChoiceChip(
                      label: Text('📍 $name'),
                      selected: _place == name,
                      onSelected: (_) => setState(() => _place = name),
                    ),
                ],
              ),
            ],
          );
        },
      );

  /// A dónde se lo llevamos (de sus direcciones guardadas).
  Widget _addressBox() {
    final dest = _dest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('¿A dónde te lo llevamos?', padding: EdgeInsets.fromLTRB(4, 18, 4, 8)),
        if (dest != null)
          PanCard(
            margin: EdgeInsets.zero,
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            color: Pan.crema,
            onTap: _chooseAddress,
            child: AddressSummary(
              address: dest,
              main: dest.id == widget.user.addresses.firstOrNull?.id,
              trailing: TextButton(onPressed: _chooseAddress, child: const Text('Cambiar')),
            ),
          )
        else
          OutlinedButton.icon(
            onPressed: _chooseAddress,
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Agregar mi dirección'),
          ),
      ],
    );
  }

  /// El total aproximado (precios y envío de hoy), el botón y lo que falta.
  List<Widget> _summaryAndButton(AppConfig? cfg) {
    final theme = Theme.of(context);
    final u = widget.user;
    final dest = _dest;
    final pieces = _cart.pieces;
    final atHome = _place.isEmpty;
    // Envío y zona de reparto: la misma cuenta que en "Tu pedido".
    final km = !atHome || cfg == null
        ? null
        : cfg.shipping.tripKm(
            baseLat: cfg.baseLat,
            baseLng: cfg.baseLng,
            homeLat: dest != null ? dest.lat : u.lat,
            homeLng: dest != null ? dest.lng : u.lng,
          );
    // Para el envío solo cuentan algunos panes (normalmente chocolatín y croissants).
    final items = _cart.items;
    final fee = km == null || pieces == 0 || !cfg!.shipping.enabled
        ? 0
        : cfg.shipping.feeFor(km: km, pieces: cfg.shipping.countedPieces(items));
    final limit = km == null || pieces == 0 ? null : cfg!.shipping.limitForItems(km: km, items: items);
    final total = _cart.subtotal + fee;

    final String? hint;
    if (_date == null) {
      hint = 'Elige un día.';
    } else if (_band == null) {
      hint = 'Elige una hora aproximada.';
    } else if (pieces == 0) {
      hint = 'Elige tu pan.';
    } else if (limit != null) {
      hint = limit.message;
    } else {
      hint = null;
    }
    final ready = hint == null && !_busy;
    return [
      AnimatedSize(
        duration: Motion.of(context, Motion.medio),
        curve: Motion.curva,
        alignment: Alignment.topCenter,
        child: pieces == 0
            ? const SizedBox(width: double.infinity)
            : PanCard(
                margin: const EdgeInsets.only(top: 4, bottom: 12),
                color: Pan.crema,
                child: Column(
                  children: [
                    _line('Pan ($pieces ${pieces == 1 ? 'pieza' : 'piezas'})', money(_cart.subtotal)),
                    _line(
                      !atHome
                          ? 'En $_place, sin envío'
                          : km == null
                              ? 'Envío'
                              : 'Envío (≈ ${kmLabel(km)})',
                      fee > 0 ? money(fee) : 'Gratis',
                    ),
                    const Divider(height: 14),
                    Row(
                      children: [
                        Text('Total aproximado', style: theme.textTheme.titleMedium),
                        const Spacer(),
                        Text(money(total), style: theme.textTheme.titleLarge!.copyWith(color: Pan.caramelo)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Con los precios de hoy. Si tienes saldo a favor o te toca pan de regalo, se aplica solo.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
      ),
      // Con la app vieja tampoco se deja pedir para otro día: primero, actualizar.
      ListenableBuilder(
        listenable: UpdateGate.instance,
        builder: (context, _) => mustUpdateToOrder(forced: cfg?.forceUpdate ?? true) && !_busy
            ? const UpdateRequiredCard()
            : HoneyButton(
                icon: Icons.event_available_rounded,
                label: _date == null ? 'Pedir para ese día' : 'Pedir para el ${dayLabel(_date!)}',
                busy: _busy,
                onPressed: ready ? _send : null,
              ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          hint ??
              'Si abrimos ese día, tu pedido queda hecho solo y te llega un aviso. '
                  'Si no podemos, también te avisamos y no pagas nada.',
          textAlign: TextAlign.center,
          style: hint != null && limit != null && hint == limit.message
              ? theme.textTheme.bodySmall!.copyWith(color: Pan.terracota, fontWeight: FontWeight.w700)
              : theme.textTheme.bodySmall,
        ),
      ),
    ];
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: Theme.of(context).textTheme.bodyMedium)),
            Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      );
}

/// Un pan para elegir: los de sabores (donas) llevan un renglón por sabor.
class _ProductPick extends StatelessWidget {
  final Product product;
  final Cart cart;
  const _ProductPick({required this.product, required this.cart});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = product;
    final qty = cart.qtyOf(p.id);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: qty > 0 ? Pan.mielClara : Pan.crema,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Text(productArt(p.name).$1, style: const TextStyle(fontSize: 19)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: theme.textTheme.titleSmall),
                    Text(
                      p.hasFlavors && qty > 0
                          ? '${money(p.price)} c/u · llevas $qty'
                          : '${money(p.price)} c/u',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!p.hasFlavors)
                QtyStepper(
                  size: 32,
                  qty: qty,
                  onAdd: () => cart.add(p),
                  onRemove: () => cart.remove(p),
                ),
            ],
          ),
          if (p.hasFlavors)
            Padding(
              padding: const EdgeInsets.only(left: 48),
              child: FlavorRows(product: p, cart: cart, stepperSize: 32),
            ),
        ],
      ),
    );
  }
}

/// Un día para elegir: "VIE 28 nov". Los días que ya están abiertos llevan un puntito verde.
class _DateChip extends StatelessWidget {
  final String date;
  final bool selected;
  final bool open;
  final VoidCallback onTap;
  const _DateChip({required this.date, required this.selected, required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final d = parseDateKey(date);
    final sub = selected ? Pan.tostado : Pan.canela;
    return Pressable(
      onTap: onTap,
      haptic: true,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.medio),
        curve: Motion.curva,
        width: 62,
        decoration: BoxDecoration(
          gradient: selected ? Pan.gradienteMiel : null,
          color: selected ? null : Pan.crema,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? Colors.transparent : const Color(0xFFEADCC4)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(DateFormat('EEE', 'es_MX').format(d).replaceAll('.', '').toUpperCase(),
                style:
                    TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: sub)),
            Text('${d.day}',
                style: const TextStyle(
                    fontFamily: 'Fraunces',
                    fontSize: 25,
                    fontWeight: FontWeight.w700,
                    color: Pan.cacao,
                    height: 1.15)),
            Text(DateFormat('MMM', 'es_MX').format(d).replaceAll('.', ''),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: sub)),
            if (open)
              Container(
                margin: const EdgeInsets.only(top: 3),
                width: 6,
                height: 6,
                decoration: const BoxDecoration(color: Pan.salvia, shape: BoxShape.circle),
              ),
          ],
        ),
      ),
    );
  }
}

/// Si el día que eligió ya está abierto: a qué hora hay entrega.
class _OpenDayNote extends StatelessWidget {
  final DeliveryDay day;
  const _OpenDayNote({required this.day});

  @override
  Widget build(BuildContext context) {
    final first = slotMinute(day.slots.first);
    final last = slotMinute(day.slots.last) + day.slotMinutes;
    final where = day.pickup == null ? 'a domicilio' : 'en ${day.pickup!.name}';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: Pan.salviaClara, borderRadius: BorderRadius.circular(14)),
      child: Text(
        'Ese día ya hay entrega $where de ${clockLabel(first)} a ${clockLabel(last)}. '
        'Si te queda, mejor haz tu pedido; si no, sugiere otra hora.',
        style: Theme.of(context).textTheme.bodySmall!.copyWith(color: const Color(0xFF3D5A31)),
      ),
    );
  }
}

/// Lo que ya pidió para otros días (de hoy en adelante), con en qué va cada uno.
/// Se puede cambiar o quitar mientras no sea pedido.
class _MyRequests extends StatelessWidget {
  final Stream<List<DayRequest>> stream;
  final Set<String> openDates;
  final void Function(DayRequest) onEdit;
  const _MyRequests({required this.stream, required this.openDates, required this.onEdit});

  @override
  Widget build(BuildContext context) => StreamBuilder<List<DayRequest>>(
        stream: stream,
        builder: (context, snap) {
          final today = dateKey(DateTime.now());
          final mine = [
            for (final r in snap.data ?? const <DayRequest>[])
              if (r.date.compareTo(today) >= 0) r
          ];
          if (mine.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Lo que has pedido para otros días'),
              for (final r in mine)
                DayOrderRequestTile(
                  request: r,
                  dayOpen: openDates.contains(r.date),
                  onTap: r.state == DayRequestState.pedido ? null : () => onEdit(r),
                ),
            ],
          );
        },
      );
}

/// Un día que pidió: qué día, qué pan, y en qué va (esperando, no habrá pan, no
/// se pudo). En la hoja de pedir otro día y en Mis pedidos. La ✕ lo quita.
class DayOrderRequestTile extends StatelessWidget {
  final DayRequest request;
  final bool dayOpen;
  final VoidCallback? onTap;
  const DayOrderRequestTile({super.key, required this.request, this.dayOpen = false, this.onTap});

  Future<void> _remove(BuildContext context) async {
    final r = request;
    // Si todavía espera, quitarlo es cancelar el pedido que se haría solo: se pregunta.
    if (r.autoOrder) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Ya no lo quieres?'),
          content:
              Text('Quitamos tu pedido del ${dayLabel(r.date)}: si abrimos ese día, ya no se hace solo.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, déjalo')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, quitarlo')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await Repo.instance.deleteDayRequest(r.id).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = request;
    final (emoji, bg, color) = switch (r.state) {
      DayRequestState.pedido => ('✅', Pan.salviaClara, Pan.salvia),
      DayRequestState.rechazada => ('😔', const Color(0xFFF8E3DC), Pan.terracota),
      DayRequestState.fallo => ('⚠️', const Color(0xFFFFF1D6), Pan.caramelo),
      DayRequestState.esperando when r.order == null && (dayOpen || r.notified) => (
          '✅',
          Pan.crema,
          Pan.salvia
        ),
      DayRequestState.esperando => ('🗓️', Pan.crema, Pan.caramelo),
    };
    final what = r.order == null ? requestItemsText(r) : r.order!.items.map(itemLabel).join(' · ');
    return PanCard(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      color: bg,
      onTap: onTap,
      child: Row(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(capitalize(dayLabel(r.date)), style: theme.textTheme.titleSmall),
                Text(
                  [
                    if (bandFor(r.band) case final b?) '${b.name} (${b.hours})',
                    r.place.isEmpty ? 'a domicilio' : 'en ${r.place}',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                if (what.isNotEmpty) Text(what, style: theme.textTheme.bodySmall),
                const SizedBox(height: 2),
                Text(
                  requestStateText(r, dayOpen: dayOpen),
                  style: theme.textTheme.bodySmall!.copyWith(color: color, fontWeight: FontWeight.w800),
                ),
                if (r.state == DayRequestState.fallo && r.reason.isNotEmpty)
                  Text(r.reason, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(
            tooltip: r.state == DayRequestState.rechazada ? 'Entendido, quitar' : 'Quitar',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => _remove(context),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta para el inicio del cliente. Con [noDays] es la grande de
/// "Todavía no hay días abiertos"; si no, la chiquita de "¿Ningún día te acomoda?".
class DayRequestCard extends StatelessWidget {
  final AppUser user;
  final bool noDays;
  const DayRequestCard({super.key, required this.user, this.noDays = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      margin: const EdgeInsets.only(top: 12),
      color: noDays ? Pan.mielClara : Pan.harina,
      onTap: () => showDayRequestSheet(context, user),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(color: Pan.papel, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const Text('🗓️', style: TextStyle(fontSize: 26, height: 1)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(noDays ? 'Todavía no hay días abiertos' : '¿Ningún día te acomoda?',
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  noDays
                      ? 'Pide para el día y la hora que quieras: si abrimos ese día, tu pedido queda hecho solo.'
                      : 'Pide para otro día: si lo abrimos, tu pedido queda hecho solo.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: Pan.caramelo),
        ],
      ),
    );
  }
}

/// Lo que hace "Pedir esto": llenar el carrito y abrir el pedido con ese día.
typedef OrderAsked = Future<void> Function(DayRequest request, DeliveryDay day, List<Product> products);

/// Arriba del menú, lo que tiene que saber de los días que pidió:
/// - "😔 El sábado 12 no habrá pan" (el dueño dijo que no), hasta que lo quita.
/// - "¡Abrimos el sábado 12!" con "Pedir esto", solo si su pedido no se pudo hacer
///   solo (o si lo pidió con una versión vieja que solo sugería el día). Sale
///   mientras ese día se pueda pedir y no tenga pedido para esa fecha.
/// Cuando su pedido se hace solo no sale nada aquí: le llega el aviso y lo ve en
/// Mis pedidos.
class AskedDayReady extends StatefulWidget {
  final AppUser user;
  final List<Product> products;
  final OrderAsked onOrder;
  const AskedDayReady({super.key, required this.user, required this.products, required this.onOrder});

  @override
  State<AskedDayReady> createState() => _AskedDayReadyState();
}

class _AskedDayReadyState extends State<AskedDayReady> {
  late final _mine = Repo.instance.myDayRequests(widget.user.uid);
  late final _days = Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now()));
  late final _orders = Repo.instance.myOrdersAll(widget.user.uid);

  @override
  Widget build(BuildContext context) => StreamBuilder<List<DayRequest>>(
        stream: _mine,
        builder: (context, mineSnap) => StreamBuilder<List<DeliveryDay>>(
          stream: _days,
          builder: (context, daysSnap) => StreamBuilder<List<BakeryOrder>>(
            stream: _orders,
            builder: (context, ordersSnap) {
              final now = DateTime.now();
              final days = daysSnap.data ?? const <DeliveryDay>[];
              // Sin sus pedidos todavía no se sabe si ya pidió: mejor no mostrar nada.
              final ready = !ordersSnap.hasData
                  ? const <DayRequest>[]
                  : readyToOrder(mineSnap.data ?? const [], days, ordersSnap.data!, now);
              final noBread = rejectedDays(mineSnap.data ?? const [], now);
              return AnimatedSize(
                duration: Motion.of(context, Motion.medio),
                curve: Motion.curva,
                alignment: Alignment.topCenter,
                child: Column(
                  children: [
                    for (final r in noBread.take(2))
                      NoBreadDayCard(
                        request: r,
                        onOk: () => Repo.instance.deleteDayRequest(r.id).catchError((_) {}),
                        onOtherDay: () =>
                            showDayRequestSheet(context, widget.user, editing: r, keepDate: false),
                      ),
                    for (final r in ready.take(2))
                      if (dayForRequest(r, days, now) case final day?)
                        AskedDayCard(
                          request: r,
                          day: day,
                          onOrder: () => widget.onOrder(r, day, widget.products),
                          onDrop: () => _drop(context, r),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
      );

  Future<void> _drop(BuildContext context, DayRequest r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Ya no lo quieres?'),
        content: Text('Lo quitamos de aquí. Si cambias de opinión, '
            'puedes pedir el ${dayLabel(r.date)} desde el menú como siempre.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, déjala')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, quitarla')),
        ],
      ),
    );
    if (ok == true) await Repo.instance.deleteDayRequest(r.id).catchError((_) {});
  }
}

/// La tarjeta verde de un día que pidió y ya abrimos.
class AskedDayCard extends StatelessWidget {
  final DayRequest request;
  final DeliveryDay day;
  final VoidCallback onOrder;
  final VoidCallback onDrop;
  const AskedDayCard({
    super.key,
    required this.request,
    required this.day,
    required this.onOrder,
    required this.onDrop,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = request;
    final what = requestItemsText(r);
    final failed = r.state == DayRequestState.fallo;
    final slot = slotForRequest(r, day);
    final when = slot != null
        ? slotLabel(slot, minutes: day.slotMinutes)
        : '${clockLabel(slotMinute(day.slots.first))} a '
            '${clockLabel(slotMinute(day.slots.last) + day.slotMinutes)}';
    final where = day.pickup == null ? 'a domicilio' : 'en ${day.pickup!.name}';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: PanCard(
        margin: EdgeInsets.zero,
        color: Pan.salviaClara,
        padding: const EdgeInsets.fromLTRB(16, 14, 6, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: const BoxDecoration(color: Pan.papel, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: const Text('🎉', style: TextStyle(fontSize: 23, height: 1)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('¡Abrimos el ${dayLabel(r.date)} como lo pediste!',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 3),
                      Text(
                        [if (what.isNotEmpty) what, 'Entrega de $when, $where'].join('\n'),
                        style: theme.textTheme.bodySmall!.copyWith(color: const Color(0xFF3D5A31)),
                      ),
                      // Su pedido no se pudo hacer solo: por qué.
                      if (failed)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Tu pedido no se pudo hacer solo${r.reason.isEmpty ? '.' : ': ${r.reason}'}',
                            style: theme.textTheme.bodySmall!
                                .copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Ya no lo quiero',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: onDrop,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: HoneyButton(
                icon: Icons.shopping_bag_rounded,
                label: what.isEmpty ? 'Hacer mi pedido' : 'Pedir esto',
                onPressed: onOrder,
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Text(
                failed ? 'Pídelo aquí con un toque.' : 'Todavía no es pedido: confírmalo aquí con un toque.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "😔 El sábado 12 no habrá pan": el dueño dijo que no a ese día. Sale arriba
/// del menú hasta que el cliente toca "Entendido" (o pide otro día).
class NoBreadDayCard extends StatelessWidget {
  final DayRequest request;
  final VoidCallback onOk;
  final VoidCallback onOtherDay;
  const NoBreadDayCard({super.key, required this.request, required this.onOk, required this.onOtherDay});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = request;
    const ink = Color(0xFF7A2E20);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: PanCard(
        margin: EdgeInsets.zero,
        color: const Color(0xFFF8E3DC),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: const BoxDecoration(color: Pan.papel, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: const Text('😔', style: TextStyle(fontSize: 23, height: 1)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('El ${dayLabel(r.date)} no habrá pan',
                          style: theme.textTheme.titleMedium!.copyWith(color: ink)),
                      const SizedBox(height: 3),
                      Text(
                        'No vamos a poder abrir ese día, así que tu pedido no se hizo y no tienes que pagar nada.',
                        style: theme.textTheme.bodySmall!.copyWith(color: ink),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(onPressed: onOk, child: const Text('Entendido')),
                FilledButton.tonalIcon(
                  onPressed: onOtherDay,
                  icon: const Icon(Icons.edit_calendar_rounded),
                  label: const Text('Pedir otro día'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
