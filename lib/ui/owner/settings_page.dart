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

/// Datos para transferencias y reglas de envío.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AppConfig>(
      stream: Repo.instance.config(),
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
        );
  }
  late final _nearMeters = TextEditingController(text: widget.initial.nearAlertMeters.toString());
  late double? _baseLat = widget.initial.baseLat;
  late final _etaSpeed = TextEditingController(text: _short(widget.initial.etaSpeedKmh));
  late final _etaStop = TextEditingController(text: _short(widget.initial.etaStopMinutes));

  static String _short(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  late bool _routeReturn = widget.initial.routeReturn;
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
        const SizedBox(height: 12),
        ShippingExamples(rules: shipping),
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
              : 'Marcado en el mapa. La ruta del día empieza aquí.'),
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
        const SectionTitle('Sabores', padding: EdgeInsets.fromLTRB(4, 4, 4, 4)),
        const FlavorsSettings(),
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
String smallOrderLabel(int? freeFrom) {
  if (freeFrom == null) return '2 piezas o más';
  if (freeFrom <= 3) return '2 piezas';
  return '2 a ${freeFrom - 1} piezas';
}

/// Cuánto le sale el envío al cliente a 5 y a 10 km, con las reglas como están
/// escritas (para ver el efecto antes de guardar).
class ShippingExamples extends StatelessWidget {
  final ShippingRules rules;
  const ShippingExamples({super.key, required this.rules});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final free = rules.freeFromPieces();
    // Hay rango de "pedido chico" salvo que sea gratis desde 2.
    final small = free == null || free > 2 ? 2 : null;
    String fee(double km, int pieces) {
      final f = rules.feeFor(km: km, pieces: pieces);
      return f == 0 ? 'gratis' : money(f);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: rules.enabled ? Pan.mielClara.withValues(alpha: 0.45) : Pan.harina.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(16),
      ),
      child: !rules.enabled
          ? Text('Así como está, todos tienen envío gratis.', style: theme.textTheme.bodySmall)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Así le sale al cliente', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final km in const [5.0, 10.0])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      [
                        'A ${km.toInt()} km: 1 pieza ${fee(km, 1)}',
                        if (small != null) '${smallOrderLabel(free)} ${fee(km, small)}',
                        if (free != null) '$free o más gratis',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 4),
                Text(
                  'Los km son de camino: la app mide en línea recta y le suma '
                  '${((rules.roadFactor - 1) * 100).round()}% por las vueltas. '
                  'Se redondea hacia arriba, de \$${rules.roundTo} en \$${rules.roundTo}.',
                  style: theme.textTheme.bodySmall?.copyWith(color: Pan.canela),
                ),
              ],
            ),
    );
  }
}
