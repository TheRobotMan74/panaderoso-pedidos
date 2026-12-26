import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../logic/promos.dart';
import '../../logic/shipping.dart';
import '../../models.dart';
import '../../services/push.dart' show signOutAndForgetPush;
import '../../services/repo.dart';
import '../customer/contact_card.dart' show defaultContactName;
import '../format.dart' show money;
import '../location_picker_page.dart';
import '../theme.dart';
import '../update_watcher.dart';
import '../widgets.dart';
import 'flavors_editor.dart';
import 'pickup_points_settings.dart';
import 'products_page.dart' show openProducts;
import 'supplies_page.dart' show openSupplies;

/// Datos para transferencias y reglas de envío.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppConfig>(
      stream: Repo.instance.ownerConfig(),
      builder: (context, snap) {
        if (!snap.hasData) return const SkeletonList(count: 3);
        return _SettingsForm(initial: snap.data!);
      },
    );
  }
}

class _SettingsForm extends StatefulWidget {
  final AppConfig initial;
  const _SettingsForm({required this.initial});

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late final _bank = TextEditingController(text: widget.initial.bankName);
  late final _clabe = TextEditingController(text: widget.initial.clabe);
  late final _holder = TextEditingController(text: widget.initial.accountHolder);
  late final _whatsapp = TextEditingController(text: widget.initial.whatsapp);
  late final _contactName = TextEditingController(text: widget.initial.contactName);
  late final _perKm = TextEditingController(text: widget.initial.shipping.pricePerKm.toStringAsFixed(2))
    ..addListener(_refresh);
  late bool _shippingEnabled = widget.initial.shipping.enabled;

  /// % del envío que pagan los pedidos chicos (de 2 piezas hasta antes del gratis).
  late final _smallPct = TextEditingController(
    text: (widget.initial.shipping.smallOrderShare * 100).round().toString(),
  )..addListener(_refresh);

  /// Desde cuántas piezas el envío es gratis (vacío = nunca).
  late final _freeFrom = TextEditingController(
    text: widget.initial.shipping.freeFromPieces()?.toString() ?? '',
  )..addListener(_refresh);

  /// Zona de reparto: hasta cuántos km se lleva (vacío = sin límite).
  late final _maxKm = TextEditingController(text: _kmText(widget.initial.shipping.maxKm))
    ..addListener(_refresh);

  /// Desde cuántos km se pide un mínimo de piezas (vacío = sin mínimo).
  late final _minFromKm = TextEditingController(text: _kmText(widget.initial.shipping.minPiecesFromKm))
    ..addListener(_refresh);

  /// Piezas mínimas lejos.
  late final _minPieces = TextEditingController(
    text: widget.initial.shipping.minPieces > 1 ? widget.initial.shipping.minPieces.toString() : '',
  )..addListener(_refresh);

  /// Panes que cuentan como pieza para el envío. Vacío = chocolatín y croissants.
  late Set<String> _shipIds = widget.initial.shipping.countProductIds.toSet();

  /// Cobro extra para los que viven lejos: desde cuántos km (vacío = sin cobro extra).
  late final _farFrom = TextEditingController(
    text: widget.initial.shipping.hasFarCharge ? _kmText(widget.initial.shipping.farFromKm) : '',
  )..addListener(_refresh);

  /// Pesos por cada km de más.
  late final _farPerKm = TextEditingController(
    text: widget.initial.shipping.hasFarCharge ? _short(widget.initial.shipping.farPerKm) : '',
  )..addListener(_refresh);

  /// Pedido grande: desde cuántas piezas baja el cobro extra (vacío = nunca).
  late final _farBig = TextEditingController(
    text: widget.initial.shipping.farBigPieces > 0 ? widget.initial.shipping.farBigPieces.toString() : '',
  )..addListener(_refresh);

  /// Qué % del cobro extra paga un pedido grande.
  late final _farBigPct = TextEditingController(
    text: (widget.initial.shipping.farBigShare * 100).round().toString(),
  )..addListener(_refresh);

  static String _kmText(double? km) => km == null ? '' : _short(km);

  static double? _kmOf(TextEditingController c) {
    final v = double.tryParse(c.text.replaceAll(',', '.').replaceAll('km', '').trim());
    return v?.clamp(0, 500).toDouble();
  }

  /// Para que el ejemplo de cuánto se cobra cambie mientras escribes.
  void _refresh() => setState(() {});

  /// Las reglas de envío como están escritas ahora mismo (aunque no se hayan guardado).
  ShippingRules get _shippingNow {
    final old = widget.initial.shipping;
    final pct = int.tryParse(_smallPct.text.trim().replaceAll('%', ''));
    final freeText = _freeFrom.text.trim();
    final free = freeText.isEmpty ? null : int.tryParse(freeText);
    final perKm = double.tryParse(_perKm.text.replaceAll(',', '.').replaceAll(r'$', '').trim());
    return old
        .copyWith(
          enabled: _shippingEnabled,
          pricePerKm: (perKm ?? old.pricePerKm).clamp(0, 500).toDouble(),
        )
        .withSimpleTiers(
          smallShare: pct == null ? old.smallOrderShare : pct.clamp(0, 100) / 100,
          freeFrom: freeText.isEmpty ? null : (free ?? old.freeFromPieces())?.clamp(2, 999),
        )
        .withLimits(
          maxKm: _kmOf(_maxKm),
          minPiecesFromKm: _kmOf(_minFromKm),
          minPieces: (int.tryParse(_minPieces.text.trim()) ?? 0).clamp(0, 999),
        )
        .withCountedProducts(_shipIds)
        .withFarCharge(
          fromKm: _kmOf(_farFrom),
          perKm: (double.tryParse(_farPerKm.text.replaceAll(',', '.').replaceAll(r'$', '').trim()) ?? 0)
              .clamp(0, 500)
              .toDouble(),
          bigPieces: (int.tryParse(_farBig.text.trim()) ?? 0).clamp(0, 999),
          bigShare: (int.tryParse(_farBigPct.text.trim().replaceAll('%', '')) ?? 50).clamp(0, 100) / 100,
        );
  }

  /// "≈ 14 min" de manejo para [km], con la velocidad promedio de Reparto.
  String _minutesFor(double km) {
    final speed = double.tryParse(_etaSpeed.text.replaceAll(',', '.')) ?? widget.initial.etaSpeedKmh;
    if (speed <= 0) return '';
    return '≈ ${(km / speed * 60).round()} min a ${_short(speed)} km/h';
  }
  late final _nearMeters = TextEditingController(text: widget.initial.nearAlertMeters.toString());
  late double? _baseLat = widget.initial.baseLat;
  late final _etaSpeed = TextEditingController(text: _short(widget.initial.etaSpeedKmh));
  late final _etaStop = TextEditingController(text: _short(widget.initial.etaStopMinutes));

  static String _short(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  late bool _routeReturn = widget.initial.routeReturn;

  /// Pedir solo con la app al día (se guarda en cuanto se mueve el switch).
  late bool _forceUpdate = widget.initial.forceUpdate;

  Future<void> _setForceUpdate(bool on) async {
    setState(() => _forceUpdate = on);
    await Repo.instance.saveForceUpdate(on);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(on
          ? 'Listo: para pedir, los clientes necesitan la versión más nueva'
          : 'Apagado: los clientes pueden pedir aunque no hayan actualizado'),
    ));
  }
  late double? _baseLng = widget.initial.baseLng;
  late bool _loyaltyOn = widget.initial.promos.loyaltyEnabled;
  late final _loyaltyGoal = TextEditingController(text: widget.initial.promos.loyaltyGoal.toString());
  late bool _welcomeOn = widget.initial.promos.welcomeEnabled;
  late final _welcomeMin = TextEditingController(text: widget.initial.promos.welcomeMinPieces.toString());
  late String _giftId = widget.initial.promos.giftProductId;

  /// Panes que suman a la tarjeta. Vacío = chocolatín y croissants (lo normal).
  late Set<String> _loyaltyIds = widget.initial.promos.loyaltyProductIds.toSet();

  Future<void> _pickBase() async {
    final picked = await Navigator.push<PickedLocation>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerPage(
          lat: _baseLat,
          lng: _baseLng,
          title: '¿De dónde sales a repartir?',
          confirmLabel: 'Salgo de aquí',
        ),
      ),
    );
    if (picked == null) return;
    setState(() {
      _baseLat = picked.lat;
      _baseLng = picked.lng;
    });
    await Repo.instance.saveBaseLocation(picked.lat, picked.lng);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Punto de salida guardado')));
  }

  Future<void> _save() async {
    await Repo.instance.saveConfig(AppConfig(
      bankName: _bank.text.trim(),
      clabe: _clabe.text.replaceAll(' ', ''),
      accountHolder: _holder.text.trim(),
      whatsapp: _whatsapp.text.replaceAll(RegExp(r'\D'), ''),
      contactName: _contactName.text.trim(),
      shipping: _shippingNow,
      nearAlertMeters:
          (int.tryParse(_nearMeters.text.trim()) ?? widget.initial.nearAlertMeters).clamp(100, 10000),
      baseLat: _baseLat,
      baseLng: _baseLng,
      routeReturn: _routeReturn,
      forceUpdate: _forceUpdate,
      etaSpeedKmh:
          (double.tryParse(_etaSpeed.text.replaceAll(',', '.')) ?? widget.initial.etaSpeedKmh).clamp(5, 90),
      etaStopMinutes:
          (double.tryParse(_etaStop.text.replaceAll(',', '.')) ?? widget.initial.etaStopMinutes).clamp(0, 30),
      promos: PromoRules(
        loyaltyEnabled: _loyaltyOn,
        loyaltyGoal:
            (int.tryParse(_loyaltyGoal.text.trim()) ?? widget.initial.promos.loyaltyGoal).clamp(2, 100),
        welcomeEnabled: _welcomeOn,
        welcomeMinPieces:
            (int.tryParse(_welcomeMin.text.trim()) ?? widget.initial.promos.welcomeMinPieces).clamp(1, 50),
        giftProductId: _giftId,
        loyaltyProductIds: _loyaltyIds.toList(),
      ),
    ));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Guardado')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shipping = _shippingNow;
    final free = shipping.freeFromPieces();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        const ProductsCard(),
        const SizedBox(height: 14),
        const SectionTitle('Datos para transferencia', padding: EdgeInsets.fromLTRB(4, 4, 4, 10)),
        TextField(
          controller: _holder,
          decoration: const InputDecoration(labelText: 'A nombre de'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _bank,
          decoration: const InputDecoration(labelText: 'Banco'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _clabe,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'CLABE'),
        ),
        const Divider(height: 40),
        const SectionTitle('Contacto y WhatsApp', padding: EdgeInsets.fromLTRB(4, 4, 4, 10)),
        TextField(
          controller: _contactName,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nombre de contacto',
            hintText: defaultContactName,
            helperText: 'Sale al final del menú de los clientes, con el WhatsApp.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _whatsapp,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'WhatsApp de la panadería',
            helperText: 'Los clientes te escriben desde su pedido y desde Contacto, al final del menú.',
            helperMaxLines: 2,
          ),
        ),
        const Divider(height: 40),
        const SectionTitle('Envío', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Cobrar envío'),
          subtitle: Text(_shippingEnabled
              ? 'Prendido: se cobra por distancia, de tu punto de salida a la casa del cliente'
              : 'Apagado: el envío es gratis para todos'),
          value: _shippingEnabled,
          onChanged: (v) => setState(() => _shippingEnabled = v),
        ),
        if (_shippingEnabled && (_baseLat == null || _baseLng == null))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Falta marcar tu punto de salida (abajo, en Reparto). Sin él no se puede cobrar envío.',
              style: theme.textTheme.bodySmall!.copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
            ),
          ),
        TextField(
          controller: _perKm,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Precio por km',
            prefixText: r'$ ',
            helperText: r'Se cobra solo la ida. De referencia: gasolina a $25 el litro y 9 km por litro ≈ $2.80 por km.',
            helperMaxLines: 3,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _smallPct,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'De ${smallOrderLabel(free)} pagan',
                  suffixText: '%',
                  helperText: '1 pieza paga el 100%',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _freeFrom,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Gratis desde',
                  suffixText: 'piezas',
                  helperText: 'Vacío = nunca gratis',
                ),
              ),
            ),
          ],
        ),
        StreamBuilder<List<Product>>(
          stream: Repo.instance.products(),
          builder: (context, snap) {
            final products = snap.data ?? const <Product>[];
            // Sin elegir nada = chocolatín y croissants; se ven marcados para que quede claro.
            final auto = const ShippingRules().countedProducts(products).map((p) => p.id).toSet();
            final shown = _shipIds.isEmpty ? auto : _shipIds;
            return Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Panes que cuentan como pieza', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    'Para el % que pagan, el envío gratis y el pedido mínimo. Los que no marques '
                    'no cuentan: 2 chocolatines + 4 donas = 2 piezas. Si quitas todos, vuelven a '
                    'contar chocolatín y croissants.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in products)
                        FilterChip(
                          label: Text(p.name),
                          selected: shown.contains(p.id),
                          onSelected: (on) => setState(() {
                            final next = {...shown};
                            on ? next.add(p.id) : next.remove(p.id);
                            // Si quedó igual que lo normal, se guarda vacío.
                            _shipIds =
                                next.length == auto.length && next.containsAll(auto) ? <String>{} : next;
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 22),
        Text('Los que viven lejos', style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(
          'Desde cierta distancia se cobra un extra por cada km de más, aunque pidan 6 piezas o '
          'más: la gasolina de ida y vuelta de esos km y tu tiempo. Se suma a lo de arriba.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _farFrom,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Cobro extra desde',
                  hintText: 'ej. 6',
                  suffixText: 'km',
                  helperText: _kmOf(_farFrom) == null ? 'Vacío = sin cobro extra' : _minutesFor(_kmOf(_farFrom)!),
                  helperMaxLines: 2,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _farPerKm,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Por cada km de más',
                  hintText: 'ej. 10',
                  prefixText: r'$ ',
                  helperText: 'Gasolina ida y vuelta ≈ ${money(shipping.pricePerKm * 2)} + tu tiempo',
                  helperMaxLines: 2,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _farBig,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Pedido grande desde',
                  hintText: 'ej. 12',
                  suffixText: 'piezas',
                  helperText: 'Vacío = sin descuento',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _farBigPct,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Paga del extra',
                  suffixText: '%',
                  helperText: '50 = la mitad',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ShippingExamples(rules: shipping),
        const SizedBox(height: 22),
        Text('Hasta dónde llevas', style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(
          'Para no perder en la gasolina con pedidos chicos que quedan lejos. El cliente lo ve '
          'antes de pedir. Los días de punto fijo y el mercadito no cambian.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _minFromKm,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Lejos, desde',
                  hintText: 'ej. 10',
                  suffixText: 'km',
                  helperText: 'Vacío = sin mínimo\n0 = todos los pedidos',
                  helperMaxLines: 2,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _minPieces,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Pedido mínimo',
                  hintText: 'ej. 6',
                  suffixText: 'piezas',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _maxKm,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Llevar a domicilio hasta',
            hintText: 'ej. 20',
            suffixText: 'km',
            helperText: 'Vacío = a cualquier distancia',
          ),
        ),
        const SizedBox(height: 12),
        DeliveryZoneSummary(rules: shipping),
        const Divider(height: 40),
        const SectionTitle('Reparto', padding: EdgeInsets.fromLTRB(4, 4, 4, 10)),
        TextField(
          controller: _nearMeters,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Avisar al cliente cuando estés a',
            suffixText: 'metros',
            helperText: '1000 m son como 2 o 3 minutos en carro',
          ),
        ),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.home_work_rounded, color: Pan.caramelo),
          title: const Text('Punto de salida'),
          subtitle: Text(_baseLat == null
              ? 'Marca tu casa o la panadería: de ahí empieza la ruta del día'
              : 'Marcado en el mapa. La ruta del día empieza aquí. El punto exacto solo lo ves tú.'),
          trailing: OutlinedButton(
            onPressed: _pickBase,
            child: Text(_baseLat == null ? 'Marcar' : 'Cambiar'),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _routeReturn,
          onChanged: (v) => setState(() => _routeReturn = v),
          title: const Text('Regreso al punto de salida al terminar'),
          subtitle: const Text('La ruta se arma pensando también en el camino de vuelta'),
        ),
        const SizedBox(height: 8),
        Text(
          'Tiempo estimado de llegada: el cliente ve en su mapa en cuántos minutos llegas, '
          'según dónde vas y las entregas que faltan antes de la suya.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _etaSpeed,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Velocidad promedio',
                  suffixText: 'km/h',
                  helperText: 'En ciudad, 20 a 30',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _etaStop,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Tardas en cada entrega',
                  suffixText: 'min',
                  helperText: 'Estacionar, entregar, cobrar',
                ),
              ),
            ),
          ],
        ),
        const Divider(height: 40),
        const SectionTitle('Entrega especial', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        const PickupPointsSettings(),
        const Divider(height: 40),
        const SectionTitle('Sabores', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        const FlavorsSettings(),
        const Divider(height: 40),
        const SectionTitle('Insumos, recetas y ganancia', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.savings_rounded, color: Pan.caramelo),
          title: const Text('Insumos y recetas'),
          subtitle: const Text('Lo que tienes, lo que te cuesta cada pan y tus compras, para ver tu ganancia real'),
          trailing: const Icon(Icons.chevron_right_rounded, color: Pan.canela),
          onTap: () => openSupplies(context),
        ),
        const Divider(height: 40),
        const SectionTitle('Promociones', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        Text(
          'El pan gratis se agrega solo al pedido y cuenta en la demanda para hornear. '
          'Solo aplica a pedidos nuevos.',
          style: theme.textTheme.bodySmall,
        ),
        StreamBuilder<List<Product>>(
          stream: Repo.instance.products(),
          builder: (context, snap) {
            final products = snap.data ?? const <Product>[];
            final auto = giftProduct(const PromoRules(), products);
            final ids = products.map((p) => p.id).toSet();
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: DropdownButtonFormField<String>(
                initialValue: ids.contains(_giftId) ? _giftId : '',
                decoration: const InputDecoration(labelText: 'Pan que se regala'),
                items: [
                  DropdownMenuItem(
                    value: '',
                    child: Text(auto == null ? 'Chocolatín' : '${auto.name} (normal)'),
                  ),
                  for (final p in products) DropdownMenuItem(value: p.id, child: Text(p.name)),
                ],
                onChanged: (v) => setState(() => _giftId = v ?? ''),
              ),
            );
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tarjeta de lealtad'),
          subtitle:
              const Text('Cada cierto número de piezas compradas de los panes que elijas, 1 pan gratis'),
          value: _loyaltyOn,
          onChanged: (v) => setState(() => _loyaltyOn = v),
        ),
        TextField(
          controller: _loyaltyGoal,
          enabled: _loyaltyOn,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '1 pan gratis cada',
            suffixText: 'piezas',
            helperText: 'Cuentan las piezas compradas desde que salió la promoción',
          ),
        ),
        StreamBuilder<List<Product>>(
          stream: Repo.instance.products(),
          builder: (context, snap) {
            final products = snap.data ?? const <Product>[];
            // Sin elegir nada = chocolatín y croissants; se ven marcados para que quede claro.
            final shown = _loyaltyIds.isEmpty
                ? loyaltyProducts(const PromoRules(), products).map((p) => p.id).toSet()
                : _loyaltyIds;
            return Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Panes que suman a la tarjeta', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    'Normalmente chocolatín y croissants. Si quitas todos, vuelven a sumar esos.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in products)
                        FilterChip(
                          label: Text(p.name),
                          selected: shown.contains(p.id),
                          onSelected: !_loyaltyOn
                              ? null
                              : (on) => setState(() {
                                    final next = {...shown};
                                    on ? next.add(p.id) : next.remove(p.id);
                                    final auto = loyaltyProducts(const PromoRules(), products)
                                        .map((x) => x.id)
                                        .toSet();
                                    // Si quedó igual que lo normal, se guarda vacío.
                                    _loyaltyIds = next.length == auto.length && next.containsAll(auto)
                                        ? <String>{}
                                        : next;
                                  }),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Pan gratis en el primer pedido'),
          subtitle: const Text('Uno por cuenta y uno por domicilio. No aplica en días especiales'),
          value: _welcomeOn,
          onChanged: (v) => setState(() => _welcomeOn = v),
        ),
        TextField(
          controller: _welcomeMin,
          enabled: _welcomeOn,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Pedido mínimo para el regalo',
            suffixText: 'piezas',
          ),
        ),
        const Divider(height: 40),
        const SectionTitle('Versión de la app', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Pedir solo con la app al día'),
          subtitle: const Text(
            'Si un cliente tiene una versión vieja, primero actualiza (con un toque) y luego pide. '
            'Apágalo solo si algo falla y no pueden actualizar.',
          ),
          value: _forceUpdate,
          onChanged: _setForceUpdate,
        ),
        const SizedBox(height: 24),
        HoneyButton(label: 'Guardar', icon: Icons.check_rounded, onPressed: _save),
        const SizedBox(height: 28),
        Center(
          child: OutlinedButton.icon(
            onPressed: signOutAndForgetPush,
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Cerrar sesión'),
          ),
        ),
        const SizedBox(height: 16),
        const VersionLabel(),
      ],
    );
  }
}

/// "2 a 5 piezas", "2 piezas" o "2 piezas o más", según desde cuántas es gratis.
/// Cómo quedan las reglas de "Hasta dónde llevas", con lo que cuesta ir y volver
/// (para decidir con números antes de guardar).
class DeliveryZoneSummary extends StatelessWidget {
  final ShippingRules rules;
  const DeliveryZoneSummary({super.key, required this.rules});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final from = rules.minPiecesFromKm;
    final max = rules.maxKm;
    final hasMin = from != null && rules.minPieces > 1;
    final lines = [
      if (hasMin && from <= 0) '🧺 Todos los pedidos a domicilio: mínimo ${rules.minPieces} piezas.',
      if (hasMin && from > 0) ...[
        '✅ Hasta ${kmLabel(from)}: piden lo que quieran.',
        if (max == null || max > from)
          '🧺 ${max == null ? 'Desde ${kmLabel(from)}' : 'De ${kmLabel(from)} a ${kmLabel(max)}'}: '
              'mínimo ${rules.minPieces} piezas.',
      ],
      if (!hasMin && max != null) '✅ Hasta ${kmLabel(max)}: piden lo que quieran.',
      if (max != null)
        '🚫 Más de ${kmLabel(max)}: no se lleva a domicilio. Le sale escribirte por WhatsApp '
            'o elegir un día de punto fijo.',
    ];
    // Lo que cuesta ir y volver al punto más lejos que se lleva (o a donde empieza el mínimo).
    final far = max ?? (hasMin && from > 0 ? from : null);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: rules.hasLimits ? Pan.mielClara.withValues(alpha: 0.45) : Pan.harina.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: lines.isEmpty
          ? Text('Así como está, se lleva a cualquier distancia y sin pedido mínimo.',
              style: theme.textTheme.bodySmall)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Así queda', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final l in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(l, style: theme.textTheme.bodySmall),
                  ),
                if (far != null && far > 0 && rules.pricePerKm > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Ir y volver a ${kmLabel(far)} ≈ ${money((far * 2 * rules.pricePerKm).roundToDouble())} '
                    'de gasolina (a ${money(rules.pricePerKm)} por km). Los km son de camino, '
                    'como el envío.',
                    style: theme.textTheme.bodySmall?.copyWith(color: Pan.canela),
                  ),
                ],
              ],
            ),
    );
  }
}

/// Hasta arriba de Ajustes: tus productos (antes tenían su pestaña abajo).
class ProductsCard extends StatelessWidget {
  const ProductsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      onTap: () => openProducts(context),
      child: Row(
        children: [
          const Text('🥐', style: TextStyle(fontSize: 26)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Tus productos', style: theme.textTheme.titleMedium),
                Text('Precios, fotos, agotados y panes nuevos', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: Pan.canela),
        ],
      ),
    );
  }
}

String smallOrderLabel(int? freeFrom) {
  if (freeFrom == null) return '2 piezas o más';
  if (freeFrom <= 3) return '2 piezas';
  return '2 a ${freeFrom - 1} piezas';
}

/// Cuánto le sale el envío al cliente a 5, 10, 15, 20 y 25 km según cuántas
/// piezas (de las que cuentan) lleve, con las reglas como están escritas (para ver
/// el efecto antes de guardar). Si a esa distancia no se lleva o le falta el
/// pedido mínimo, también se ve.
class ShippingExamples extends StatelessWidget {
  final ShippingRules rules;
  const ShippingExamples({super.key, required this.rules});

  /// Las piezas que se enseñan: 1, un pedido chico, desde donde es gratis y un pedido grande.
  static List<int> columnsFor(ShippingRules rules) {
    final free = rules.freeFromPieces();
    final small = free == null ? 4 : (free > 2 ? math.min(4, free - 1) : null);
    final big = rules.hasFarCharge ? (rules.farBigPieces > 0 ? rules.farBigPieces : 12) : null;
    return {1, ?small, ?free, ?big}.toList()..sort();
  }

  /// Lo que se ve en una casilla: "$60", "gratis", "mín. 6" o "no llega".
  static String cell(ShippingRules rules, double km, int pieces) {
    final limit = rules.limitFor(km: km, pieces: pieces);
    if (limit is TooFar) return 'no llega';
    if (limit is TooFew) return 'mín. ${limit.minPieces}';
    final f = rules.feeFor(km: km, pieces: pieces);
    return f == 0 ? 'gratis' : money(f);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cols = columnsFor(rules);
    final small = theme.textTheme.bodySmall!;
    final bold = small.copyWith(fontWeight: FontWeight.w800, color: Pan.cacao);
    Widget pad(Widget w) => Padding(padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2), child: w);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: rules.enabled ? Pan.mielClara.withValues(alpha: 0.45) : Pan.harina.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: !rules.enabled
          ? Text('Así como está, todos tienen envío gratis.', style: small)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Así le sale al cliente', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {0: IntrinsicColumnWidth()},
                  children: [
                    TableRow(children: [
                      pad(Text('Vive a', style: bold)),
                      for (final n in cols)
                        pad(Text('$n ${n == 1 ? 'pieza' : 'piezas'}', style: bold, textAlign: TextAlign.end)),
                    ]),
                    for (final km in const [5.0, 10.0, 15.0, 20.0, 25.0])
                      TableRow(children: [
                        pad(Text('${km.toInt()} km', style: bold)),
                        for (final n in cols)
                          pad(Text(cell(rules, km, n), style: small, textAlign: TextAlign.end)),
                      ]),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Piezas = solo los panes que cuentan. Los km son de camino: la app mide en línea '
                  'recta y le suma ${((rules.roadFactor - 1) * 100).round()}% por las vueltas. '
                  'Se redondea hacia arriba, de \$${rules.roundTo} en \$${rules.roundTo}.',
                  style: small.copyWith(color: Pan.canela),
                ),
              ],
            ),
    );
  }
}
