import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../logic/cart.dart';
import '../../logic/credit.dart';
import '../../logic/geo.dart' show distanceLabel;
import '../../logic/pickup_points.dart';
import '../../logic/promos.dart';
import '../../logic/schedule.dart';
import '../../logic/shipping.dart';
import '../../logic/stock.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../../services/update_gate.dart';
import '../format.dart';
import '../order_placed.dart';
import '../pickup_widgets.dart';
import '../product_image.dart';
import '../promo_widgets.dart';
import '../stock_widgets.dart';
import '../theme.dart';
import '../update_gate_widgets.dart';
import '../widgets.dart';
import 'day_request_sheet.dart';
import 'addresses.dart';
import 'contact_card.dart' show contactPhoneOf;
import 'delivery_limit_notice.dart';
import 'flavor_picker.dart';
import 'my_orders_page.dart' show whatsAppUrl;

/// Confirmar pedido: día, horario, forma de pago y captura de transferencia.
/// [initialDate] y [initialSlot] llegan ya puestos cuando viene de "¡Abrimos el
/// día que pediste!" (el cliente los puede cambiar); [initialPlace] también, si
/// lo pidió con entrega especial (por ejemplo en Acuity).
class CheckoutPage extends StatefulWidget {
  final AppUser user;
  final Cart cart;
  final String? initialDate;
  final String? initialSlot;
  final String? initialPlace;
  const CheckoutPage({
    super.key,
    required this.user,
    required this.cart,
    this.initialDate,
    this.initialSlot,
    this.initialPlace,
  });

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final _notes = TextEditingController();
  late String? _date = widget.initialDate;
  late String? _slot = widget.initialDate == null ? null : widget.initialSlot;
  PaymentMethod _payment = PaymentMethod.transferencia;
  /// La captura elegida, ya leída (así sirve igual en Android y en la web del iPhone).
  Uint8List? _proof;
  int _proofKey = 0;
  bool _busy = false;

  /// Envío calculado con la configuración más reciente. El servidor hace la misma
  /// cuenta y, si le sale otra cosa, no hace el pedido sin que el cliente la vea.
  int _fee = 0;

  /// Km de ida a la dirección elegida (null si falta el mapa o es día especial).
  double? _km;

  /// Total que se veía cuando subió la captura (para avisarle si después cambia).
  double? _proofTotal;

  /// Nombre del pan que se regala (para el festejo).
  String? _giftName;

  /// Su saldo a favor (null mientras no se sabe). Se descuenta solo del total;
  /// el servidor hace la misma cuenta.
  double? _balance;

  /// Lo que se descuenta de su saldo con este envío.
  double _creditFor(int fee) => _balance == null ? 0 : creditToUse(_balance!, widget.cart.subtotal + fee);

  /// Lo que paga con este envío (ya con su saldo a favor).
  double _toPayFor(int fee) => widget.cart.subtotal + fee - _creditFor(fee);

  /// A dónde se entrega (de sus direcciones guardadas; empieza en la principal).
  late SavedAddress? _dest = widget.user.addresses.firstOrNull;

  /// Eligió "Entrega especial en …" (un lugar que el dueño deja elegir cualquier
  /// día, como Acuity) en vez de su dirección. Null = a domicilio. En un día
  /// especial no cuenta: ahí todos van al lugar de ese día.
  late String? _pointName = widget.initialPlace;

  /// Los lugares guardados del dueño (config/puntos); solo se ofrecen los que él prendió.
  late final _savedPoints = Repo.instance.pickupPoints();

  late final _creditStream = Repo.instance.credit(widget.user.uid);

  @override
  void initState() {
    super.initState();
    // Antes de pedir, que la app esté al día (si ya se revisó hace poco, no se repite).
    UpdateGate.instance.check(maxAge: const Duration(minutes: 1));
  }

  Future<void> _chooseAddress() async {
    final a = await pickAddress(context, uid: widget.user.uid, selectedId: _dest?.id);
    if (a != null && mounted) setState(() => _dest = a);
  }

  Future<void> _pickProof() async {
    final x = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 80,
    );
    if (x == null) return;
    final bytes = await x.readAsBytes();
    if (!mounted) return;
    setState(() {
      _proof = bytes;
      _proofKey++;
      _proofTotal = _toPayFor(_fee);
    });
  }

  Future<void> _place(DeliveryDay day, PickupPoint? chosen) async {
    setState(() => _busy = true);
    try {
      String? proofPath;
      // Si su saldo a favor cubre todo, no hay nada que pagar (ni captura que subir).
      final covered = _creditFor(_fee) > 0 && _toPayFor(_fee) < 0.01;
      if (_payment == PaymentMethod.transferencia && _proof != null && !covered) {
        proofPath = await Repo.instance.uploadPaymentProof(widget.user.uid, _proof!);
      }
      final u = widget.user;
      final dest = _dest;
      // Día especial: todos se entregan en el mismo lugar (el servidor también lo pone).
      // Si no, el lugar de entrega especial que eligió (Acuity…), o su dirección.
      final point = day.pickup ?? chosen;
      BakeryOrder order(int fee) => BakeryOrder(
        id: '',
        customerId: u.uid,
        customerName: u.name,
        phone: u.phone,
        address: point?.label ?? dest?.address ?? u.address,
        addressNotes: point?.notes ?? dest?.notes ?? u.addressNotes,
        items: widget.cart.items,
        deliveryDate: day.date,
        slot: _slot!,
        paymentMethod: _payment,
        paymentProofPath: proofPath,
        // Por distancia desde el punto de salida (logic/shipping.dart). El servidor hace
        // la misma cuenta; si le sale otro número, no hace el pedido (ver abajo).
        shippingFee: fee,
        notes: _notesFor(fee),
        lat: point?.lat ?? (dest != null ? dest.lat : u.lat),
        lng: point?.lng ?? (dest != null ? dest.lng : u.lng),
      );
      int gifts;
      try {
        gifts = await Repo.instance.createOrder(
          order(_fee),
          creditShown: _balance == null ? null : _creditFor(_fee),
          chosenPoint: day.pickup == null ? chosen?.name : null,
        );
      } on ShippingChanged catch (e) {
        // Por ejemplo, el dueño cambió el precio por km mientras pedía. Se le enseña
        // el envío nuevo y él decide: nunca se cobra algo que no vio.
        if (!mounted) return;
        final ok = await _confirmNewFee(e.fee);
        if (!ok) {
          if (mounted) setState(() => _busy = false);
          return;
        }
        gifts = await Repo.instance.createOrder(
          order(e.fee),
          creditShown: _balance == null ? null : _creditFor(e.fee),
          chosenPoint: day.pickup == null ? chosen?.name : null,
        );
      }
      if (!mounted) {
        widget.cart.clear();
        return;
      }
      // Primero el festejo (con el pedido todavía a la vista) y luego se vacía el carrito.
      await showOrderPlaced(
        context,
        gift: gifts > 0 && _giftName != null ? '$gifts $_giftName' : null,
        // Pidió con transferencia sin captura: recordarle dónde subirla.
        proofLater: _payment == PaymentMethod.transferencia && _proof == null && !covered,
      );
      widget.cart.clear();
      if (!mounted) return;
      Navigator.pop(context, true);
    } on ShippingChanged catch (e) {
      // Cambió otra vez justo en ese ratito: que lo vuelva a revisar.
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('El envío cambió a ${money(e.fee.toDouble())}. Revisa tu total y vuelve a intentar.')),
      );
    } on NeedsUpdate catch (e) {
      // La app está vieja: el servidor no dejó pedir. Sale el botón para actualizar.
      if (!mounted) return;
      setState(() => _busy = false);
      UpdateGate.instance.serverSaysUpdate(e.kind);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } on RejectedByServer catch (e) {
      // Por ejemplo: alguien más se llevó los últimos panes justo antes.
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo enviar el pedido. Intenta de nuevo. ($e)')),
      );
    }
  }

  /// (total de la captura, total ahora) si el total cambió después de subir la captura.
  (double, double)? _proofGap([int? fee]) {
    final at = _proofTotal;
    if (_payment != PaymentMethod.transferencia || _proof == null || at == null) return null;
    final now = _toPayFor(fee ?? _fee);
    return (now - at).abs() < 0.5 ? null : (at, now);
  }

  /// Sus notas, y si su captura es de otro total, una línea para que el dueño lo vea.
  String _notesFor(int fee) {
    final note = _notes.text.trim();
    final gap = _proofGap(fee);
    if (gap == null) return note;
    final line = '💸 Mi captura es de ${money(gap.$1)}; el total quedó en ${money(gap.$2)}.';
    return note.isEmpty ? line : '$note\n$line';
  }

  /// El servidor calculó otro envío: se lo enseñamos antes de hacer el pedido.
  Future<bool> _confirmNewFee(int fee) async {
    final total = _toPayFor(fee);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('El envío cambió'),
        content: Text([
          'Tu envío ahora es de ${money(fee.toDouble())} (antes ${money(_fee.toDouble())}).',
          'Tu total queda en ${money(total)}.',
          if (_payment == PaymentMethod.transferencia && _proof != null)
            'Si ya transferiste, la diferencia la arreglas al recibir tu pan.',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Revisar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sí, pedir')),
        ],
      ),
    );
    return ok == true;
  }

  /// Su dirección queda fuera de la zona de reparto: WhatsApp con el mensaje ya escrito.
  Future<void> _whatsAppFar(AppConfig cfg, DeliveryLimit limit) async {
    final u = widget.user;
    final where = _dest?.address ?? u.address;
    final text = 'Hola Panaderoso 🐻, soy ${u.name}. Quiero hacer un pedido '
        '(${widget.cart.pieces} pieza${widget.cart.pieces == 1 ? '' : 's'}) pero mi dirección'
        '${where.isEmpty ? '' : ' ($where)'} queda a ≈ ${kmLabel(limit.km)}. ¿Me lo pueden llevar?';
    final ok = await launchUrl(whatsAppUrl(contactPhoneOf(cfg), text), mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('No se pudo abrir WhatsApp. ¿Lo tienes instalado?')));
    }
  }

  /// Pedir para otro día (que no está abierto), con lo que trae en el carrito.
  void _suggestDay() => showDayRequestSheet(context, widget.user, cart: widget.cart);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tu pedido')),
      body: StreamBuilder<List<DeliveryDay>>(
        stream: Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now())),
        builder: (context, daysSnap) => StreamBuilder<AppConfig>(
          stream: Repo.instance.config(),
          builder: (context, cfgSnap) => StreamBuilder<List<Product>>(
            stream: Repo.instance.products(),
            builder: (context, prodSnap) => StreamBuilder<Map<String, DayStock>>(
              stream: Repo.instance.dayStocks(fromDate: dateKey(DateTime.now())),
              builder: (context, stockSnap) => StreamBuilder<List<BakeryOrder>>(
                stream: Repo.instance.myOrdersAll(widget.user.uid),
                builder: (context, ordersSnap) => StreamBuilder<CustomerCredit>(
                  stream: _creditStream,
                  builder: (context, creditSnap) => StreamBuilder<List<PickupPoint>>(
                  stream: _savedPoints,
                  builder: (context, pointsSnap) {
                if (!daysSnap.hasData || !cfgSnap.hasData) {
                  return const SkeletonList(count: 3);
                }
                // Sin internet o sin permiso todavía: no se descuenta nada (se queda para después).
                _balance = creditSnap.hasData ? creditSnap.data!.balance : null;
                final days = orderableDays(daysSnap.data!, DateTime.now());
                final selected = days.where((d) => d.date == _date).firstOrNull;
                return _body(
                  days,
                  selected,
                  cfgSnap.data!,
                  products: prodSnap.data ?? const [],
                  stocks: stockSnap.data ?? const {},
                  myOrders: ordersSnap.data,
                  points: customerPickupPoints(pointsSnap.data ?? const []),
                );
              },
                ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(
    List<DeliveryDay> days,
    DeliveryDay? day,
    AppConfig cfg, {
    required List<Product> products,
    required Map<String, DayStock> stocks,
    List<BakeryOrder>? myOrders,
    List<PickupPoint> points = const [],
  }) {
    final theme = Theme.of(context);
    final cart = widget.cart;
    final byId = {for (final p in products) p.id: p};
    final need = needByGroup(cart.items, byId);
    final over = day == null ? const <String>[] : overLimit(day, stocks[day.date], need);
    final d = Motion.of(context, Motion.medio);
    final u = widget.user;
    final dest = _dest;
    // Todos los días abiertos son de punto fijo: todavía no se ve su dirección.
    final onlyPickupDays = day == null && days.isNotEmpty && days.every((d) => d.isPickup);
    // En un día a domicilio puede elegir, en vez de su dirección, un lugar de
    // entrega especial (Acuity…): sin envío, como un día especial.
    final choosing = day?.pickup == null && !onlyPickupDays;
    final chosen = choosing ? chosenPickupPoint(points, _pointName) : null;
    final pickup = day?.pickup ?? chosen;
    // Km de camino a la dirección elegida (null en día especial o si falta el mapa).
    final tripKm = pickup != null || onlyPickupDays
        ? null
        : cfg.shipping.tripKm(
            baseLat: cfg.baseLat,
            baseLng: cfg.baseLng,
            homeLat: dest != null ? dest.lat : u.lat,
            homeLng: dest != null ? dest.lng : u.lng,
          );
    // Cuenta vieja sin su casa en el mapa: sin eso no se puede saber el envío.
    final needsPin = pickup == null &&
        !onlyPickupDays &&
        cfg.shipping.needsPin(
          baseLat: cfg.baseLat,
          baseLng: cfg.baseLng,
          homeLat: dest != null ? dest.lat : u.lat,
          homeLng: dest != null ? dest.lng : u.lng,
        );
    _km = cfg.shipping.enabled ? tripKm : null;
    // Para el envío solo cuentan algunos panes (normalmente chocolatín y croissants):
    // 2 chocolatines + 4 donas cuentan como 2 piezas.
    final counted = cfg.shipping.countedPieces(cart.items);
    final notCounted = cfg.shipping.notCountedNames(cart.items);
    final quote = _km == null || cart.isEmpty ? null : cfg.shipping.quoteFor(km: _km!, pieces: counted);
    _fee = quote?.fee ?? 0;
    // Muy lejos, o muy poquito para lo lejos que está (Ajustes → Envío). El servidor
    // hace la misma revisión; aquí se ve antes de pedir, con qué puede hacer.
    final limit = tripKm == null || cart.isEmpty ? null : cfg.shipping.limitForItems(km: tripKm, items: cart.items);
    // La captura de la transferencia ya no es obligatoria para pedir: se puede subir
    // después desde Mis pedidos.
    final canPlace =
        !_busy && day != null && _slot != null && !cart.isEmpty && over.isEmpty && limit == null && !needsPin;
    final total = cart.subtotal + _fee;
    // Saldo a favor: se descuenta todo lo que alcance; si sobra, se queda para después.
    final credit = _creditFor(_fee);
    final toPay = total - credit;
    final covered = credit > 0 && toPay < 0.01;
    final leftover = (_balance ?? 0) - credit;

    // Pan gratis que le va a tocar (el servidor lo vuelve a revisar y lo pone).
    final gift = giftProduct(cfg.promos, products);
    _giftName = gift?.name;
    final preview = gift == null || myOrders == null
        ? const GiftPreview()
        : previewGifts(
            rules: cfg.promos,
            myOrders: myOrders,
            items: cart.items,
            pickupDay: pickup != null,
          );
    // Día especial: avisar que el regalo de bienvenida no se pierde.
    final welcomeSaved = pickup != null &&
        gift != null &&
        myOrders != null &&
        previewGifts(rules: cfg.promos, myOrders: myOrders, items: cart.items).welcome;
    final welcomeMissing = gift != null &&
            pickup == null &&
            myOrders != null &&
            cfg.promos.welcomeEnabled &&
            isFirstOrder(myOrders) &&
            cart.pieces < cfg.promos.welcomeMinPieces
        ? cfg.promos.welcomeMinPieces - cart.pieces
        : 0;
    final freeFrom = cfg.shipping.enabled ? cfg.shipping.freeFromPieces() : null;
    // "de chocolatín o croissant" (nada si todos los panes cuentan).
    final ofWhat = cfg.shipping.allCount(products) ? '' : ' de ${cfg.shipping.countedWhat(products, or: true)}';
    final missingForFree = freeFrom == null ? 0 : freeFrom - counted;

    String? hint;
    if (day == null) {
      hint = 'Elige el día de entrega.';
    } else if (over.isNotEmpty) {
      hint = 'Ese día ya no alcanza el pan para tu pedido. Quita algunas piezas o elige otro día.';
    } else if (limit is TooFew) {
      hint = 'Para llevarlo a esta dirección te falta${limit.missing == 1 ? '' : 'n'} '
          '${limit.missing} pieza${limit.missing == 1 ? '' : 's'}.';
    } else if (limit is TooFar) {
      hint = 'Esta dirección queda fuera de la zona de reparto.';
    } else if (needsPin) {
      hint = 'Marca tu casa en el mapa: en "Entregar en", edita tu dirección.';
    } else if (_slot == null) {
      hint = 'Elige un horario.';
    }

    // En tablet o plegable abierto, el pedido queda en una columna centrada.
    return ReadableList(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      builder: (context, pad) => ListView(
      padding: pad,
      children: [
        // ----- Productos -----
        FadeSlideIn(
          child: PanCard(
            child: Column(
              children: [
                for (final i in cart.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: Pan.mielClara,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(productArt(i.name).$1, style: const TextStyle(fontSize: 20)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${i.qty} × ${i.name}', style: theme.textTheme.titleSmall),
                              OrderItemFlavors(item: i),
                            ],
                          ),
                        ),
                        Text(money(i.total), style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                for (final (kind, qty) in [
                  if (preview.welcome) (giftWelcome, 1),
                  if (preview.loyalty > 0) (giftLoyalty, preview.loyalty),
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: Pan.salviaClara,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: const Text('🎁', style: TextStyle(fontSize: 20)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('$qty × ${gift!.name}', style: theme.textTheme.titleSmall),
                        ),
                        GiftTag(kind: kind),
                      ],
                    ),
                  ),
                if (welcomeSaved)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '🎁 Tu ${gift.name} de bienvenida se guarda para tu primer pedido a domicilio',
                        style: theme.textTheme.bodySmall?.copyWith(color: Pan.salvia),
                      ),
                    ),
                  ),
                if (welcomeMissing > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Con $welcomeMissing pieza${welcomeMissing == 1 ? '' : 's'} más, '
                        'tu primer pedido lleva 1 ${gift!.name} de regalo 🎁',
                        style: theme.textTheme.bodySmall?.copyWith(color: Pan.salvia),
                      ),
                    ),
                  ),
                const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: _DashedLine()),
                Row(
                  children: [
                    Text('Envío', style: theme.textTheme.bodyMedium),
                    const Spacer(),
                    if (_fee > 0)
                      Text(money(_fee.toDouble()), style: theme.textTheme.bodyMedium)
                    else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Pan.salviaClara,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text('Gratis',
                          style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF3F6B33))),
                    ),
                  ],
                ),
                // Si le faltan piezas para llevarlo, eso se explica abajo (en Entregar en).
                if (quote != null && _fee > 0 && limit == null)
                  ShippingWhy(
                    quote: quote,
                    rules: cfg.shipping,
                    notCounted: notCounted,
                    notCountedPieces: cart.pieces - counted,
                    countedWhat: cfg.shipping.countedWhat(products),
                    ofWhat: ofWhat,
                    missingForFree: missingForFree,
                  ),
                if (credit > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      children: [
                        const Text('💰', style: TextStyle(fontSize: 16)),
                        const SizedBox(width: 6),
                        Text('Tu saldo a favor', style: theme.textTheme.bodyMedium),
                        const Spacer(),
                        Text('−${money(credit)}',
                            style: theme.textTheme.bodyMedium!
                                .copyWith(color: Pan.salvia, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(credit > 0 ? 'Total a pagar' : 'Total', style: theme.textTheme.titleLarge),
                    const Spacer(),
                    Text(money(toPay),
                        style: theme.textTheme.headlineSmall!.copyWith(color: Pan.caramelo)),
                  ],
                ),
                if (credit > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        [
                          if (covered) 'Tu saldo a favor cubre todo tu pedido 🎉',
                          if (leftover >= 0.01) 'Te quedan ${money(leftover)} a favor para tu siguiente pedido.',
                        ].join(' '),
                        style: theme.textTheme.bodySmall?.copyWith(color: Pan.salvia),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // ----- Día y horario -----
        const SectionTitle('¿Qué día lo quieres?'),
        if (days.isEmpty)
          PanCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Text('🗓️', style: TextStyle(fontSize: 28)),
                    SizedBox(width: 12),
                    Expanded(child: Text('Por ahora no hay días de entrega abiertos.')),
                  ],
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: _suggestDay,
                  icon: const Icon(Icons.edit_calendar_rounded),
                  label: const Text('Pedir para otro día'),
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: (days.any((d) => d.isPickup) ? 136 : 118) + (_sameDay(days) ? 16 : 0),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              // La última tarjeta es "Otro día", para sugerir uno que no esté abierto.
              itemCount: days.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => i == days.length
                  ? FadeSlideIn(index: i + 1, child: _OtherDayCard(onTap: _suggestDay))
                  : FadeSlideIn(
                index: i + 1,
                child: _DayCard(
                  day: days[i],
                  // Si ese día hay dos repartos (p. ej. Acuity temprano y a domicilio
                  // al mediodía), cada tarjeta dice a qué hora empieza.
                  time: days.where((d) => d.day == days[i].day).length > 1
                      ? 'Desde ${clockLabel(dayStartMinute(days[i]))}'
                      : null,
                  fits: overLimit(days[i], stocks[days[i].date], need).isEmpty,
                  left: _leftFor(days[i], stocks[days[i].date], need),
                  selected: days[i].date == _date,
                  onTap: () => setState(() {
                    _date = days[i].date;
                    _slot = null;
                  }),
                ),
              ),
            ),
          ),
        if (days.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '¿Ningún día te acomoda? Toca "Otro día": si lo abrimos, tu pedido se hace solo.',
              style: theme.textTheme.bodySmall?.copyWith(color: Pan.canela),
            ),
          ),
        AnimatedSize(
          duration: d,
          curve: Motion.curva,
          alignment: Alignment.topCenter,
          child: day == null
              ? const SizedBox(width: double.infinity)
              : Column(
                  key: ValueKey(day.date),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _stockBox(day, stocks[day.date], need, byId),
                    const SectionTitle('Horario'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (i, s) in day.slots.indexed)
                          FadeSlideIn(
                            index: i,
                            offset: 10,
                            skipWhenScrolled: false,
                            child: _Pill(
                              icon: Icons.schedule_rounded,
                              label: slotLabel(s, minutes: day.slotMinutes),
                              selected: s == _slot,
                              onTap: () => setState(() => _slot = s),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
        ),

        // ----- Dirección (o el lugar del día especial) -----
        if (day?.pickup != null) ...[
          // Día especial: todos al lugar de ese día (no hay nada que elegir).
          const SectionTitle('Entregar en'),
          PickupDayNotice(day: day!, showDate: false),
        ] else if (onlyPickupDays) ...[
          // Todos los días abiertos son de punto fijo: no tiene caso mostrar su casa.
          const SectionTitle('Entregar en'),
          const PanCard(
            child: Row(
              children: [
                Text('📍', style: TextStyle(fontSize: 24)),
                SizedBox(width: 12),
                Expanded(
                  child: Text('Estos días se entrega en un punto fijo. Elige el día para ver el lugar.'),
                ),
              ],
            ),
          ),
        ] else ...[
          const SectionTitle('Entregar en'),
          // A domicilio (su casa u otra de sus direcciones) o la entrega especial
          // en un lugar que el dueño deja elegir cualquier día (Acuity…).
          if (points.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Pill(
                    icon: Icons.home_rounded,
                    label: 'A domicilio',
                    selected: chosen == null,
                    onTap: () => setState(() => _pointName = null),
                  ),
                  for (final p in points)
                    _Pill(
                      icon: Icons.location_on_rounded,
                      label: 'Entrega especial en ${p.name}',
                      selected: chosen != null && chosen.sameAs(p),
                      onTap: () => setState(() => _pointName = p.name),
                    ),
                ],
              ),
            ),
          if (chosen != null)
            ChosenPickupNotice(point: chosen)
          else ...[
          if (dest != null)
            PanCard(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
              onTap: _chooseAddress,
              child: AddressSummary(
                address: dest,
                main: dest.id == u.addresses.firstOrNull?.id,
                trailing: TextButton(onPressed: _chooseAddress, child: const Text('Cambiar')),
              ),
            ),
          // Muy lejos o le faltan piezas: se ve aquí mismo, antes de pedir.
          if (limit != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: DeliveryLimitNotice(
                limit: limit,
                pickupDays: days.any((d) => d.isPickup),
                points: points,
                onPickPoint: (p) => setState(() => _pointName = p.name),
                onAddMore: () => Navigator.pop(context),
                onChangeAddress: u.addresses.length > 1 ? _chooseAddress : null,
                onWhatsApp: () => _whatsAppFar(cfg, limit),
              ),
            )
          // El envío depende de la dirección: que se vea aquí mismo al cambiarla.
          else if (_km != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: Text(
                _fee > 0
                    ? 'Envío a esta dirección: ${money(_fee.toDouble())} (≈ ${distanceLabel(_km! * 1000)})'
                    : 'Envío gratis a esta dirección 🎉',
                style: theme.textTheme.bodySmall?.copyWith(color: Pan.caramelo, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],

        // ----- Pago -----
        const SectionTitle('¿Cómo vas a pagar?'),
        if (covered)
          PanCard(
            color: Pan.salviaClara,
            child: Row(
              children: [
                const Text('💰', style: TextStyle(fontSize: 26)),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'No tienes que pagar nada: tu saldo a favor cubre todo este pedido.',
                    style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          )
        else ...[
        Row(
          children: [
            Expanded(
              child: _PayOption(
                emoji: '🏦',
                label: 'Transferencia',
                selected: _payment == PaymentMethod.transferencia,
                onTap: () => setState(() => _payment = PaymentMethod.transferencia),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PayOption(
                emoji: '💵',
                label: 'Efectivo al recibir',
                selected: _payment == PaymentMethod.efectivo,
                onTap: () => setState(() => _payment = PaymentMethod.efectivo),
              ),
            ),
          ],
        ),
        AnimatedSize(
          duration: d,
          curve: Motion.curva,
          alignment: Alignment.topCenter,
          child: _payment == PaymentMethod.transferencia
              ? Padding(padding: const EdgeInsets.only(top: 10), child: _transferBox(cfg))
              : const SizedBox(width: double.infinity),
        ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _notes,
          decoration: InputDecoration(
            labelText: pickup != null ? 'Notas (opcional, ej. cómo te reconocemos)' : 'Notas para la entrega (opcional)',
            prefixIcon: const Icon(Icons.edit_note_rounded),
          ),
        ),
        const SizedBox(height: 22),
        // Con la app vieja no se puede pedir: en lugar del botón, el de actualizar.
        ListenableBuilder(
          listenable: UpdateGate.instance,
          builder: (context, _) => AnimatedSwitcher(
            duration: Motion.of(context, Motion.medio),
            child: mustUpdateToOrder(forced: cfg.forceUpdate) && !_busy
                ? const UpdateRequiredCard(key: ValueKey('actualizar'))
                : HoneyButton(
                    key: const ValueKey('pedir'),
                    icon: Icons.shopping_bag_rounded,
                    label: _busy
                        ? 'Enviando…'
                        : covered
                            ? 'Hacer pedido · lo paga tu saldo'
                            : 'Hacer pedido · ${money(toPay)}',
                    busy: _busy,
                    onPressed: canPlace ? () => _place(day, chosen) : null,
                  ),
          ),
        ),
        AnimatedSwitcher(
          duration: Motion.of(context, Motion.rapido),
          child: hint == null || days.isEmpty
              ? const SizedBox(height: 8)
              : Padding(
                  key: ValueKey(hint),
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(hint, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                ),
        ),
      ],
    ),
    );
  }

  /// Lo que queda ese día de los panes que lleva el carrito (null = sin límite).
  int? _leftFor(DeliveryDay day, DayStock? stock, Map<String, int> need) {
    final lefts = [for (final k in need.keys) ?remainingFor(day, stock, k)];
    if (lefts.isEmpty) return null;
    return lefts.reduce((a, b) => a + b);
  }

  /// Contador en vivo de los panes que quedan ese día, solo de lo que lleva el carrito.
  Widget _stockBox(DeliveryDay day, DayStock? stock, Map<String, int> need, Map<String, Product> byId) {
    final groups = [
      for (final g in stockGroups(byId.values.toList()))
        if (need.containsKey(g.key) && day.stock.containsKey(g.key)) g,
    ];
    if (groups.isEmpty) return const SizedBox(width: double.infinity);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: PanCard(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Pan disponible ese día', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final g in groups) ...[
              StockMeter(
                label: g.label,
                detail: g.shared ? g.productNames : null,
                left: remainingFor(day, stock, g.key) ?? 0,
                limit: day.stock[g.key]!,
              ),
              if (need[g.key]! > (remainingFor(day, stock, g.key) ?? 0))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    (remainingFor(day, stock, g.key) ?? 0) == 0
                        ? 'Ya no quedan de ${g.label} ese día. Prueba otro día.'
                        : 'Llevas ${need[g.key]} y solo ${remainingText(remainingFor(day, stock, g.key)!)}. '
                            'Quita ${need[g.key]! - remainingFor(day, stock, g.key)!} o elige otro día.',
                    style: theme.textTheme.bodySmall!
                        .copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _transferBox(AppConfig cfg) {
    final theme = Theme.of(context);
    return PanCard(
      margin: EdgeInsets.zero,
      color: const Color(0xFFFFF7E4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (cfg.clabe.isEmpty)
            const Text('Pide los datos de la cuenta por WhatsApp.')
          else ...[
            Text('Transfiere ${money(_toPayFor(_fee))} a:', style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(cfg.accountHolder, style: theme.textTheme.titleMedium),
            Text(cfg.bankName, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
              decoration: BoxDecoration(
                color: Pan.papel,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFF0E0C2)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText('CLABE ${cfg.clabe}',
                        style: const TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                  ),
                  IconButton(
                    tooltip: 'Copiar CLABE',
                    icon: const Icon(Icons.copy_rounded, color: Pan.caramelo),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: cfg.clabe));
                      HapticFeedback.lightImpact();
                      ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(content: Text('CLABE copiada ✓')));
                    },
                  ),
                ],
              ),
            ),
          ],
          if (_proofGap() case (final at, final now)) ...[
            const SizedBox(height: 10),
            Text(
              now > at
                  ? 'Ojo: tu total cambió de ${money(at)} a ${money(now)} después de subir tu captura. '
                      'Si ya transferiste ${money(at)}, los ${money(now - at)} que faltan los pagas al recibir.'
                  : 'Tu total bajó de ${money(at)} a ${money(now)} después de subir tu captura. '
                      'Si ya transferiste ${money(at)}, Panaderoso te ajusta la diferencia (${money(at - now)}).',
              style: theme.textTheme.bodySmall!.copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.medio),
            child: _proof == null
                ? const SizedBox.shrink()
                : Padding(
                    key: ValueKey(_proofKey),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(_proof!,
                          height: 160, width: double.infinity, fit: BoxFit.cover, cacheHeight: 480),
                    ),
                  ),
          ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _pickProof,
              icon: Icon(_proof == null ? Icons.upload_rounded : Icons.check_circle_rounded),
              label: Text(_proof == null ? 'Subir captura' : 'Cambiar captura'),
            ),
          ),
          if (_proof == null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.schedule_rounded, size: 16, color: Pan.caramelo),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '¿Todavía no transfieres? Puedes hacer tu pedido y subir tu captura después, '
                    'en Mis pedidos.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// ¿Hay dos repartos el mismo día en la lista?
bool _sameDay(List<DeliveryDay> days) => days.map((d) => d.day).toSet().length < days.length;

/// Tarjetita de día: "LUN / 23 / nov". Se pinta de miel al elegirla.
/// Tarjeta al final de la fila de días para sugerir otro día y hora.
class _OtherDayCard extends StatelessWidget {
  final VoidCallback onTap;
  const _OtherDayCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      haptic: true,
      child: Container(
        width: 78,
        decoration: BoxDecoration(
          color: Pan.papel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Pan.caramelo.withValues(alpha: 0.55), width: 1.4),
          boxShadow: Pan.sombra,
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.edit_calendar_rounded, color: Pan.caramelo, size: 28),
            SizedBox(height: 6),
            Text(
              'Otro\ndía',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Pan.cacao, height: 1.15),
            ),
            SizedBox(height: 3),
            Text(
              'Pídelo',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Pan.caramelo),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayCard extends StatelessWidget {
  final DeliveryDay day;

  /// "Desde 7:45" cuando ese día hay más de un reparto.
  final String? time;
  final bool selected;
  final VoidCallback onTap;

  /// Si el carrito cabe en el cupo de ese día.
  final bool fits;

  /// Panes que quedan ese día de lo que lleva el carrito (null = sin límite).
  final int? left;
  const _DayCard({
    required this.day,
    required this.selected,
    required this.onTap,
    this.time,
    this.fits = true,
    this.left,
  });

  @override
  Widget build(BuildContext context) {
    final date = parseDateKey(day.date);
    return Pressable(
      onTap: onTap,
      haptic: true,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.medio),
        curve: Motion.curva,
        width: 78,
        decoration: BoxDecoration(
          gradient: selected ? Pan.gradienteMiel : null,
          color: selected ? null : Pan.papel,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? Colors.transparent : const Color(0xFFEADCC4)),
          boxShadow: selected
              ? const [BoxShadow(color: Color(0x55E8960F), blurRadius: 14, offset: Offset(0, 6))]
              : Pan.sombra,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(DateFormat('EEE', 'es_MX').format(date).replaceAll('.', '').toUpperCase(),
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: selected ? Pan.tostado : Pan.canela)),
            Text('${date.day}',
                style: TextStyle(
                    fontFamily: 'Fraunces', fontSize: 30, fontWeight: FontWeight.w700, color: Pan.cacao, height: 1.15)),
            Text(DateFormat('MMM', 'es_MX').format(date).replaceAll('.', ''),
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Pan.tostado : Pan.canela)),
            if (time != null)
              Text(
                time!,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: selected ? Pan.cacao : Pan.tostado,
                ),
              ),
            if (day.pickup != null)
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
                child: Text(
                  '📍 ${day.pickup!.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: selected ? Pan.cacao : Pan.caramelo,
                  ),
                ),
              ),
            if (!fits || left != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: AnimatedCount(
                  !fits ? (left == 0 ? 'Agotado' : 'No alcanza') : 'Quedan $left',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: !fits ? Pan.terracota : (selected ? Pan.cacao : Pan.salvia),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _Pill({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        haptic: true,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.medio),
          curve: Motion.curva,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? Pan.cacao : Pan.papel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? Pan.cacao : const Color(0xFFEADCC4)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: selected ? Pan.miel : Pan.canela),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                      fontWeight: FontWeight.w800, color: selected ? Pan.crema : Pan.cacao)),
            ],
          ),
        ),
      );
}

class _PayOption extends StatelessWidget {
  final String emoji;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _PayOption({required this.emoji, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        haptic: true,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.medio),
          curve: Motion.curva,
          height: 92,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFFFF4D6) : Pan.papel,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? Pan.miel : const Color(0xFFEADCC4), width: selected ? 2 : 1),
            boxShadow: Pan.sombra,
          ),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(emoji, style: const TextStyle(fontSize: 26, height: 1)),
                  Text(label, style: const TextStyle(fontWeight: FontWeight.w800, height: 1.15)),
                ],
              ),
              Positioned(
                top: 0,
                right: 0,
                child: AnimatedScale(
                  scale: selected ? 1 : 0,
                  duration: Motion.of(context, Motion.medio),
                  curve: Motion.rebote,
                  child: const Icon(Icons.check_circle_rounded, color: Pan.caramelo, size: 22),
                ),
              ),
            ],
          ),
        ),
      );
}

class _DashedLine extends StatelessWidget {
  const _DashedLine();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) => Row(
          children: [
            for (var i = 0; i < c.maxWidth ~/ 9; i++)
              Container(
                width: 5,
                height: 1.5,
                margin: const EdgeInsets.only(right: 4),
                color: const Color(0xFFE2CFAF),
              ),
          ],
        ),
      );
}
