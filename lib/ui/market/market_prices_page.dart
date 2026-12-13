import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';

/// Precios fijos del mercadito: los pones una vez y cada mercadito que abres
/// sale con ellos (config/mercadito, campo "precios"). Van aparte de los
/// precios a domicilio, que no cambian. "Igual que la vez pasada" copia las
/// piezas y respeta estos precios.
class MarketPricesPage extends StatefulWidget {
  /// Hay un mercadito abierto: ese se queda con sus precios.
  final bool marketOpen;
  const MarketPricesPage({super.key, this.marketOpen = false});

  @override
  State<MarketPricesPage> createState() => _MarketPricesPageState();
}

class _MarketPricesPageState extends State<MarketPricesPage> {
  late final _products = Repo.instance.products();
  late final _prices = Repo.instance.marketPrices();
  late final _extras = Repo.instance.marketExtras().handleError((_) {});

  Future<void> _edit(Product p, double? fixed) async {
    final r = await showDialog<_PriceEdit>(
      context: context,
      builder: (_) => _PriceDialog(
        name: p.name,
        current: fixed ?? p.price,
        appPrice: p.price,
        canReset: fixed != null,
      ),
    );
    if (r == null || !mounted) return;
    // Sin await: con mala señal se guarda en el celular y se sube después.
    unawaited(
        Repo.instance.setMarketPrice(p.id, r.price).catchError((Object e) => debugPrint('Mercadito: $e')));
  }

  Future<void> _editExtra(MarketExtra x, List<MarketExtra> all) async {
    final r = await showDialog<_PriceEdit>(
      context: context,
      builder: (_) => _PriceDialog(name: x.name, current: x.price),
    );
    final price = r?.price;
    if (price == null || !mounted) return;
    final next = [
      for (final e in all) e.id == x.id ? e.copyWith(price: price) : e,
    ];
    unawaited(Repo.instance.saveMarketExtras(next).catchError((Object e) => debugPrint('Mercadito: $e')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Precios del mercadito')),
      body: StreamBuilder<List<Product>>(
        stream: _products,
        builder: (context, ps) => StreamBuilder<Map<String, double>>(
          stream: _prices,
          builder: (context, fs) => StreamBuilder<List<MarketExtra>>(
            stream: _extras,
            builder: (context, xs) {
              final products = ps.data;
              // Sin conexión y sin nada guardado: como si no hubiera precios fijos.
              final fixed = fs.data ?? (fs.hasError ? const <String, double>{} : null);
              if (ps.hasError) {
                return EmptyState(title: 'No cargaron los panes', message: '${ps.error}');
              }
              if (products == null || fixed == null) {
                return const SkeletonList(count: 4, withImage: true);
              }
              final sorted = [...products]..sort((a, b) {
                  if (a.available != b.available) return a.available ? -1 : 1;
                  return a.sortOrder.compareTo(b.sortOrder);
                });
              final extras = xs.data ?? const <MarketExtra>[];
              final cards = <Widget>[
                for (final p in sorted)
                  _PriceCard(
                    name: p.name,
                    imageUrl: p.imageUrl,
                    note: p.available ? null : 'No está en el menú de pedidos',
                    price: fixed[p.id] ?? p.price,
                    appPrice: p.price,
                    fixed: fixed.containsKey(p.id),
                    onTap: () => _edit(p, fixed[p.id]),
                  ),
              ];
              return ReadableList(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                builder: (context, pad) => ListView(
                  padding: pad,
                  children: [
                    Text(
                      'Ponlos una vez y cada mercadito que abras sale con estos precios. '
                      'En los pedidos a domicilio no cambia nada.',
                      style: theme.textTheme.bodyMedium!.copyWith(color: Pan.canela),
                    ),
                    if (widget.marketOpen) ...[
                      const SizedBox(height: 10),
                      PanCard(
                        color: Pan.cieloClaro,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                        child: Text(
                          'El mercadito que ya está abierto se queda con sus precios. '
                          'Para cambiar uno de hoy: Cambiar panes → toca el precio.',
                          style: theme.textTheme.bodySmall!.copyWith(color: Pan.cacao),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    for (final (i, c) in cards.indexed) FadeSlideIn(index: i, child: c),
                    if (extras.isNotEmpty) ...[
                      const SectionTitle('☕  Solo en el mercadito'),
                      for (final x in extras)
                        _PriceCard(
                          name: x.name,
                          price: x.price,
                          fixed: true,
                          onTap: () => _editExtra(x, extras),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                        child: Text(
                          'Para agregar o quitar algo de aquí: Abrir mercadito → "Agregar otra cosa".',
                          style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Lo que regresa el cuadro de precio. [price] null = quitar el precio fijo
/// (vuelve al de domicilio).
class _PriceEdit {
  final double? price;
  const _PriceEdit(this.price);
}

class _PriceDialog extends StatefulWidget {
  final String name;
  final double current;

  /// Precio a domicilio (null = algo que solo se vende en el mercadito).
  final double? appPrice;

  /// Sale "Igual que a domicilio" para quitar el precio fijo.
  final bool canReset;
  const _PriceDialog({required this.name, required this.current, this.appPrice, this.canReset = false});

  @override
  State<_PriceDialog> createState() => _PriceDialogState();
}

class _PriceDialogState extends State<_PriceDialog> {
  late final _c = TextEditingController(text: widget.current.toStringAsFixed(0));
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    final v = double.tryParse(_c.text.trim().replaceAll(',', '.'));
    if (v == null || v < 0) {
      setState(() => _error = 'Escribe el precio, por ejemplo 30.');
      return;
    }
    Navigator.pop(context, _PriceEdit(v));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = widget.appPrice;
    return AlertDialog(
      title: Text('${widget.name} en el mercadito'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            app == null
                ? 'Solo sale en la caja del mercadito.'
                : 'A domicilio sigue a ${money(app)}; ese no cambia.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(prefixText: r'$ ', errorText: _error),
            onSubmitted: (_) => _done(),
          ),
          if (widget.canReset && app != null) ...[
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, const _PriceEdit(null)),
              icon: const Icon(Icons.undo_rounded, size: 18),
              label: Text('Quitar el fijo (sale a ${money(app)})'),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _done, child: const Text('Listo')),
      ],
    );
  }
}

/// Un pan con su precio del mercadito (y el de domicilio, chiquito).
class _PriceCard extends StatelessWidget {
  final String name;
  final String? imageUrl;
  final String? note;
  final double price;

  /// Precio a domicilio (null = solo se vende en el mercadito).
  final double? appPrice;
  final bool fixed;
  final VoidCallback onTap;
  const _PriceCard({
    required this.name,
    this.imageUrl,
    this.note,
    required this.price,
    this.appPrice,
    required this.fixed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final app = appPrice;
    final sub = [
      note,
      if (app != null) fixed ? 'A domicilio ${money(app)}' : 'Igual que a domicilio',
    ].nonNulls;
    return PanCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      child: Row(
        children: [
          if (app != null) ...[
            ProductImage(url: imageUrl, name: name, size: 54, radius: 14),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleMedium),
                for (final s in sub) Text(s, style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedCount(
                    money(price),
                    style: theme.textTheme.titleLarge!.copyWith(color: fixed ? Pan.caramelo : Pan.canela),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.edit_note_rounded, size: 18, color: Pan.canela),
                ],
              ),
              if (fixed && app != null) const FixedPriceTag(),
            ],
          ),
        ],
      ),
    );
  }
}

/// Letrerito "fijo" junto a un precio fijo del mercadito.
class FixedPriceTag extends StatelessWidget {
  const FixedPriceTag({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(8)),
        child: const Text(
          'fijo',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Pan.tostado),
        ),
      );
}

/// Tarjeta del panel del mercadito: qué precios fijos tienes y botón para
/// cambiarlos.
class MarketPricesCard extends StatefulWidget {
  /// Hay un mercadito abierto (ver MarketPricesPage.marketOpen).
  final bool marketOpen;
  const MarketPricesCard({super.key, this.marketOpen = false});

  @override
  State<MarketPricesCard> createState() => _MarketPricesCardState();
}

class _MarketPricesCardState extends State<MarketPricesCard> {
  late final _products = Repo.instance.products().handleError((_) {});
  late final _prices = Repo.instance.marketPrices().handleError((_) {});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<List<Product>>(
      stream: _products,
      builder: (context, ps) => StreamBuilder<Map<String, double>>(
        stream: _prices,
        builder: (context, fs) {
          final products = [...?ps.data]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
          final fixed = fs.data ?? const {};
          final set = [
            for (final p in products)
              if (fixed[p.id] case final v?) (name: p.name, price: v),
          ];
          return PanCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration:
                          BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(14)),
                      child: const Icon(Icons.sell_rounded, color: Pan.caramelo),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        set.isEmpty
                            ? 'Ponle a cada pan su precio para el mercadito, una sola vez. '
                                'Sin precio fijo sale el de domicilio.'
                            : 'Cada mercadito que abras sale con estos precios:',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
                if (set.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in set)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration:
                              BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(14)),
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(text: '${s.name} '),
                              TextSpan(
                                text: money(s.price),
                                style: const TextStyle(fontWeight: FontWeight.w900, color: Pan.caramelo),
                              ),
                            ]),
                            style: const TextStyle(fontWeight: FontWeight.w700, color: Pan.tostado),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => MarketPricesPage(marketOpen: widget.marketOpen),
                    )),
                    icon: Icon(set.isEmpty ? Icons.add_rounded : Icons.edit_rounded),
                    label: Text(set.isEmpty ? 'Poner precios del mercadito' : 'Cambiar precios'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
