import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/day_route.dart' show basePoint;
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';

/// Abre "Lo que te cuesta cada pan".
Future<void> openCosts(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CostsPage()));

/// Lo que te cuesta hacer cada pan (y el café), para sacar la ganancia real en
/// Ventas. Ver logic/costs.dart.
class CostsPage extends StatefulWidget {
  const CostsPage({super.key});

  @override
  State<CostsPage> createState() => _CostsPageState();
}

class _CostsPageState extends State<CostsPage> {
  late final Stream<List<Product>> _products = Repo.instance.products();
  late final Stream<List<MarketExtra>> _extras = Repo.instance.marketExtras().handleError((_) {});
  late final Stream<CostBook> _costs = Repo.instance.costs();
  late final Stream<AppConfig> _config = Repo.instance.config().handleError((_) {});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Lo que te cuesta cada pan')),
    body: StreamBuilder<List<Product>>(
      stream: _products,
      builder: (context, pSnap) => StreamBuilder<List<MarketExtra>>(
        stream: _extras,
        builder: (context, xSnap) => StreamBuilder<CostBook>(
          stream: _costs,
          builder: (context, cSnap) => StreamBuilder<AppConfig>(
            stream: _config,
            builder: (context, aSnap) {
              if (cSnap.hasError) {
                return EmptyState(title: 'No cargaron tus costos', message: '${cSnap.error}');
              }
              if (!pSnap.hasData || !cSnap.hasData) return const SkeletonList(count: 4);
              return CostsBody(
                products: pSnap.data!,
                extras: xSnap.data ?? const [],
                costs: cSnap.data!,
                config: aSnap.data ?? const AppConfig(),
                now: DateTime.now(),
              );
            },
          ),
        ),
      ),
    ),
  );
}

/// La lista de panes con su costo (separada para poder probarla y para las capturas).
class CostsBody extends StatelessWidget {
  final List<Product> products;
  final List<MarketExtra> extras;
  final CostBook costs;
  final AppConfig config;
  final DateTime now;
  const CostsBody({
    super.key,
    required this.products,
    this.extras = const [],
    required this.costs,
    this.config = const AppConfig(),
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final withCost = products.where((p) => costs[p.id]?.current != null).length;
    final children = <Widget>[
      PanCard(
        color: Pan.harina,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('🧮', style: TextStyle(fontSize: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Pon cuánto te cuesta hacer una pieza', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Harina, mantequilla, relleno, huevo, la bolsa… Si no lo sabes, sácalo con tu receta: '
                    'pones lo que compras, lo que usas en una tanda y cuántas piezas salen. '
                    'Con eso, Ventas te dice tu ganancia real.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (products.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      withCost == products.length
                          ? 'Ya tienen costo todos tus panes ✓'
                          : 'Tienen costo $withCost de ${products.length} panes.',
                      style: theme.textTheme.bodySmall!.copyWith(
                        fontWeight: FontWeight.w800,
                        color: withCost == products.length ? Pan.salvia : Pan.caramelo,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      const SectionTitle('Pan'),
      if (products.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Todavía no tienes panes en el catálogo.', style: theme.textTheme.bodyMedium),
        ),
      for (final p in products)
        CostRow(
          id: p.id,
          name: p.name,
          price: p.price,
          cost: costs[p.id],
          onTap: () => showCostEditor(context, id: p.id, name: p.name, price: p.price, current: costs[p.id]),
        ),
      if (extras.isNotEmpty) ...[
        const SectionTitle('Solo en el mercadito'),
        for (final x in extras)
          CostRow(
            id: x.id,
            name: x.name,
            price: x.price,
            cost: costs[x.id],
            extra: true,
            onTap: () => showCostEditor(
              context,
              id: x.id,
              name: x.name,
              price: x.price,
              current: costs[x.id],
              extra: true,
            ),
          ),
      ],
      const SectionTitle('Gasolina del reparto'),
      GasCostCard(costs: costs, config: config),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
        child: Text(
          'Si cambias un costo, cuenta desde hoy: lo que ya vendiste se queda con el costo que tenía. '
          'Solo tú ves estos números; tus clientes no.',
          style: theme.textTheme.bodySmall,
        ),
      ),
    ];
    return ReadableList(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      builder: (context, pad) => ListView.builder(
        padding: pad,
        itemCount: children.length,
        itemBuilder: (context, i) => FadeSlideIn(index: i, child: children[i]),
      ),
    );
  }
}

/// Un pan con lo que cuesta y lo que te deja. Al tocarlo se edita.
class CostRow extends StatelessWidget {
  final String id;
  final String name;
  final double price;
  final ItemCost? cost;
  final bool extra;
  final VoidCallback onTap;
  const CostRow({
    super.key,
    required this.id,
    required this.name,
    required this.price,
    this.cost,
    this.extra = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = cost?.current;
    final left = c == null ? null : price - c;
    return PanCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        children: [
          SizedBox(width: 36, child: Text(productArt(name).$1, style: const TextStyle(fontSize: 24))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleSmall),
                Text(
                  'Lo vendes a ${moneyCents(price)}${cost?.recipe?.perPiece != null ? ' · con receta' : ''}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (c == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(12)),
              child: const Text(
                'Poner costo',
                style: TextStyle(fontWeight: FontWeight.w800, color: Pan.caramelo),
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  'Cuesta ${moneyCents(c)}',
                  style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800),
                ),
                Text(
                  left! >= 0 ? 'Te deja ${moneyCents(left)}' : 'Pierdes ${moneyCents(-left)}',
                  style: theme.textTheme.bodySmall!.copyWith(
                    fontWeight: FontWeight.w800,
                    color: left >= 0 ? Pan.salvia : Pan.terracota,
                  ),
                ),
              ],
            ),
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right_rounded, color: Pan.canela),
        ],
      ),
    );
  }
}

/// Restar o no la gasolina, y a cuánto el km.
class GasCostCard extends StatefulWidget {
  final CostBook costs;
  final AppConfig config;
  const GasCostCard({super.key, required this.costs, required this.config});

  @override
  State<GasCostCard> createState() => _GasCostCardState();
}

class _GasCostCardState extends State<GasCostCard> {
  late bool _on = widget.costs.gas;
  late final _perKm = TextEditingController(
    text: widget.costs.gasPerKm == null ? '' : _plain(widget.costs.gasPerKm!),
  );
  Timer? _debounce;

  @override
  void dispose() {
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _save();
    }
    _perKm.dispose();
    super.dispose();
  }

  void _save() =>
      unawaited(Repo.instance.saveGasCost(on: _on, perKm: parseMoney(_perKm.text)).catchError((Object _) {}));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cfg = widget.config;
    final shippingKm = cfg.shipping.pricePerKm;
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Restar la gasolina'),
            subtitle: Text(
              'Aproximada: con la ruta de cada día que repartiste, de tu punto de salida a cada casa'
              '${cfg.routeReturn ? ' y de regreso' : ''}, igual que el cobro de envío.',
            ),
            value: _on,
            onChanged: (v) {
              setState(() => _on = v);
              _save();
            },
          ),
          if (_on) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _perKm,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Gasolina por km',
                prefixText: r'$ ',
                hintText: _plain(shippingKm),
                helperText: 'Vacío = ${moneyCents(shippingKm)}, el mismo precio por km del envío (Ajustes).',
                helperMaxLines: 2,
              ),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 700), _save);
              },
            ),
            if (basePoint(cfg) == null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Falta tu punto de salida (Ajustes → Reparto): sin él no cuenta el camino desde tu casa.',
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: Pan.terracota,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

String _plain(double v) {
  final s = v.toStringAsFixed(2);
  return s.endsWith('.00')
      ? s.substring(0, s.length - 3)
      : (s.endsWith('0') ? s.substring(0, s.length - 1) : s);
}

/// Hoja para poner el costo de un pan, con la calculadora de receta.
Future<void> showCostEditor(
  BuildContext context, {
  required String id,
  required String name,
  required double price,
  ItemCost? current,
  bool extra = false,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      CostEditor(id: id, name: name, price: price, current: current, extra: extra, now: DateTime.now()),
);

/// Un renglón de insumo mientras se edita (con sus cajitas de texto).
class _IngredientRow {
  final TextEditingController name;
  final TextEditingController buyQty;
  final TextEditingController buyPrice;
  final TextEditingController useQty;
  CostUnit buyUnit;
  CostUnit useUnit;
  final Key key = UniqueKey();

  _IngredientRow(Ingredient i)
    : name = TextEditingController(text: i.name),
      buyQty = TextEditingController(text: i.buyQty <= 0 ? '' : _plain(i.buyQty)),
      buyPrice = TextEditingController(text: i.buyPrice <= 0 ? '' : _plain(i.buyPrice)),
      useQty = TextEditingController(text: i.useQty <= 0 ? '' : _plain(i.useQty)),
      buyUnit = i.buyUnit,
      useUnit = i.useUnit;

  Ingredient get value => Ingredient(
    name: name.text.trim(),
    buyQty: parseMoney(buyQty.text) ?? 0,
    buyUnit: buyUnit,
    buyPrice: parseMoney(buyPrice.text) ?? 0,
    useQty: parseMoney(useQty.text) ?? 0,
    useUnit: useUnit,
  );

  void dispose() {
    name.dispose();
    buyQty.dispose();
    buyPrice.dispose();
    useQty.dispose();
  }
}

class CostEditor extends StatefulWidget {
  final String id;
  final String name;
  final double price;
  final ItemCost? current;
  final bool extra;
  final DateTime now;

  /// Empieza con la calculadora abierta (para las capturas).
  final bool openRecipe;
  const CostEditor({
    super.key,
    required this.id,
    required this.name,
    required this.price,
    this.current,
    this.extra = false,
    required this.now,
    this.openRecipe = false,
  });

  @override
  State<CostEditor> createState() => _CostEditorState();
}

class _CostEditorState extends State<CostEditor> {
  late final _cost = TextEditingController(
    text: widget.current?.current == null ? '' : _plain(widget.current!.current!),
  );
  late final _pieces = TextEditingController(
    text: (widget.current?.recipe?.pieces ?? 0) > 0 ? '${widget.current!.recipe!.pieces}' : '',
  );
  late final List<_IngredientRow> _rows = [
    for (final i in widget.current?.recipe?.ingredients ?? const <Ingredient>[]) _IngredientRow(i),
  ];
  late bool _recipeOpen = widget.openRecipe || (widget.current?.recipe?.perPiece != null);

  /// Cambiar el costo: desde hoy (false) o para todo lo vendido (true).
  bool _everything = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _cost.addListener(_refresh);
    if (_recipeOpen && _rows.isEmpty) _rows.add(_IngredientRow(const Ingredient()));
  }

  @override
  void dispose() {
    _cost.dispose();
    _pieces.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  Recipe get _recipe =>
      Recipe(pieces: int.tryParse(_pieces.text.trim()) ?? 0, ingredients: [for (final r in _rows) r.value]);

  /// Cuando cambia la receta, el costo por pieza se pone solo.
  void _recipeChanged() {
    final per = _recipe.perPiece;
    if (per != null) {
      final t = per.toStringAsFixed(2);
      if (_cost.text != t) _cost.text = t;
    }
    setState(() {});
  }

  void _addRow() {
    setState(() => _rows.add(_IngredientRow(const Ingredient())));
  }

  void _removeRow(_IngredientRow r) {
    setState(() => _rows.remove(r));
    r.dispose();
    _recipeChanged();
  }

  double? get _value => parseMoney(_cost.text);

  Future<void> _save() async {
    final v = _value;
    if (v == null) return;
    setState(() => _busy = true);
    final today = dateKey(widget.now);
    final recipe = _recipe;
    final base = widget.current ?? ItemCost(id: widget.id, name: widget.name);
    final next = base.withCost(
      double.parse(v.toStringAsFixed(2)),
      today: today,
      everything: _everything,
      name: widget.name,
      recipe: recipe,
    );
    final saved = ItemCost(
      id: next.id,
      name: next.name,
      history: next.history,
      recipe: recipe.isEmpty ? null : recipe,
    );
    final messenger = ScaffoldMessenger.of(context);
    // Sin await: se guarda aunque no haya señal y se sube después.
    unawaited(
      Repo.instance.saveItemCost(saved).catchError((Object e) {
        messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar el costo ($e)')));
      }),
    );
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text('Listo: ${widget.name} cuesta ${moneyCents(v)} ✓')));
  }

  Future<void> _remove() async {
    final messenger = ScaffoldMessenger.of(context);
    unawaited(Repo.instance.removeItemCost(widget.id).catchError((Object _) {}));
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text('Se quitó el costo de ${widget.name}')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final v = _value;
    final typed = _cost.text.trim().isNotEmpty;
    final old = widget.current?.current;
    final changed = old != null && v != null && (v - old).abs() >= 0.005;
    final left = v == null ? null : widget.price - v;
    final unit = widget.extra ? 'cada uno' : 'por pieza';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(productArt(widget.name).$1, style: const TextStyle(fontSize: 28)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(widget.name, style: theme.textTheme.headlineSmall)),
                ],
              ),
              const SizedBox(height: 2),
              Text('Lo vendes a ${moneyCents(widget.price)} $unit.', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _cost,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$ ]')),
                  LengthLimitingTextInputFormatter(9),
                ],
                style: theme.textTheme.headlineSmall,
                decoration: InputDecoration(
                  labelText: widget.extra
                      ? '¿Cuánto te cuesta cada uno?'
                      : '¿Cuánto te cuesta hacer una pieza?',
                  prefixText: r'$ ',
                  helperText: widget.extra
                      ? 'Café, vaso, tapa, azúcar, crema…'
                      : 'Insumos: harina, mantequilla, relleno, huevo, la bolsa…',
                  helperMaxLines: 2,
                  errorText: typed && v == null ? 'Escribe una cantidad, por ejemplo 9.50' : null,
                ),
              ),
              if (left != null) ...[
                const SizedBox(height: 10),
                _ProfitPreview(price: widget.price, cost: v!, unit: unit),
              ],
              const SizedBox(height: 14),
              _RecipeHeader(
                open: _recipeOpen,
                onTap: () => setState(() {
                  _recipeOpen = !_recipeOpen;
                  if (_recipeOpen && _rows.isEmpty) _rows.add(_IngredientRow(const Ingredient()));
                }),
              ),
              ClipRect(
                child: AnimatedSize(
                  duration: Motion.of(context, Motion.medio),
                  curve: Motion.curva,
                  alignment: Alignment.topCenter,
                  child: !_recipeOpen ? const SizedBox(width: double.infinity) : _recipeEditor(theme),
                ),
              ),
              if (changed) ...[
                const SizedBox(height: 16),
                Text('¿Desde cuándo cuenta?', style: theme.textTheme.titleSmall),
                RadioGroup<bool>(
                  groupValue: _everything,
                  onChanged: (x) => setState(() => _everything = x ?? false),
                  child: Column(
                    children: [
                      RadioListTile<bool>(
                        contentPadding: EdgeInsets.zero,
                        value: false,
                        title: const Text('Desde hoy'),
                        subtitle: Text('Lo que ya vendiste se queda con ${moneyCents(old)}.'),
                      ),
                      const RadioListTile<bool>(
                        contentPadding: EdgeInsets.zero,
                        value: true,
                        title: Text('Para todo'),
                        subtitle: Text('También lo que ya vendiste (para corregir un error).'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              HoneyButton(
                label: 'Guardar',
                icon: Icons.check_rounded,
                busy: _busy,
                onPressed: v == null ? null : _save,
              ),
              if (old != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextButton(onPressed: _remove, child: const Text('Quitar el costo')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recipeEditor(ThemeData theme) {
    final r = _recipe;
    final per = r.perPiece;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                widget.extra ? 'De una preparación salen' : 'De una tanda salen',
                style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              width: 96,
              child: TextField(
                controller: _pieces,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(4),
                ],
                textAlign: TextAlign.center,
                decoration: const InputDecoration(isDense: true, hintText: '24'),
                onChanged: (_) => _recipeChanged(),
              ),
            ),
            const SizedBox(width: 8),
            Text(widget.extra ? 'vasos' : 'piezas', style: theme.textTheme.bodyMedium),
          ],
        ),
        const SizedBox(height: 10),
        for (final row in _rows)
          _IngredientEditor(
            key: row.key,
            row: row,
            onChanged: _recipeChanged,
            onRemove: () => _removeRow(row),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addRow,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Agregar insumo'),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(14)),
          child: Text(
            per != null
                ? 'La tanda te cuesta ${moneyCents(r.batchCost)} ÷ ${r.pieces} = ${moneyCents(per)} $unitShort'
                : r.pieces <= 0
                ? 'Pon cuántas ${widget.extra ? 'vasos' : 'piezas'} salen y lo que usas: el costo se saca solo.'
                : 'Pon lo que pagas y lo que usas de cada insumo: el costo se saca solo.',
            style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao),
          ),
        ),
      ],
    );
  }

  String get unitShort => widget.extra ? 'cada uno' : 'por pieza';
}

class _RecipeHeader extends StatelessWidget {
  final bool open;
  final VoidCallback onTap;
  const _RecipeHeader({required this.open, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(16)),
      child: Row(
        children: [
          const Text('🧮', style: TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '¿No sabes cuánto? Sácalo con tu receta',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          AnimatedRotation(
            turns: open ? 0.5 : 0,
            duration: Motion.of(context, Motion.rapido),
            child: const Icon(Icons.expand_more_rounded, color: Pan.canela),
          ),
        ],
      ),
    ),
  );
}

/// "Te deja $25.50 por pieza: te quedas con $73 de cada $100".
class _ProfitPreview extends StatelessWidget {
  final double price;
  final double cost;
  final String unit;
  const _ProfitPreview({required this.price, required this.cost, required this.unit});

  @override
  Widget build(BuildContext context) {
    final left = price - cost;
    final good = left >= 0;
    final pct = price <= 0 ? null : (left / price * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: good ? Pan.salviaClara : const Color(0xFFF8E1DC),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        good
            ? 'Te deja ${moneyCents(left)} $unit${pct != null ? ': te quedas con \$$pct de cada \$100.' : '.'}'
            : '¡Ojo! Pierdes ${moneyCents(-left)} $unit: te cuesta más de lo que lo vendes.',
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontWeight: FontWeight.w800, color: good ? Pan.salvia : Pan.terracota),
      ),
    );
  }
}

/// Un insumo: "Compras 1 kg a $180 · Usas 250 g = $45".
class _IngredientEditor extends StatefulWidget {
  final _IngredientRow row;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  const _IngredientEditor({super.key, required this.row, required this.onChanged, required this.onRemove});

  @override
  State<_IngredientEditor> createState() => _IngredientEditorState();
}

class _IngredientEditorState extends State<_IngredientEditor> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final row = widget.row;
    final cost = row.value.cost;
    const dense = InputDecoration(
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    );
    final label = theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w800);
    void changed() {
      setState(() {});
      widget.onChanged();
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 10),
      decoration: BoxDecoration(
        color: Pan.crema,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEADBC3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: row.name,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: dense.copyWith(hintText: 'Insumo (ej. Mantequilla)'),
                  onChanged: (_) => changed(),
                ),
              ),
              IconButton(
                tooltip: 'Quitar insumo',
                onPressed: widget.onRemove,
                icon: const Icon(Icons.delete_outline_rounded, color: Pan.canela),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                SizedBox(width: 62, child: Text('Compras', style: label)),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: row.buyQty,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    decoration: dense.copyWith(hintText: '1'),
                    onChanged: (_) => changed(),
                  ),
                ),
                const SizedBox(width: 6),
                _UnitPicker(
                  value: row.buyUnit,
                  options: CostUnit.values,
                  onChanged: (u) {
                    row.buyUnit = u;
                    if (row.useUnit.family != u.family) row.useUnit = u.small;
                    changed();
                  },
                ),
                const SizedBox(width: 6),
                Text('a', style: label),
                const SizedBox(width: 6),
                Expanded(
                  flex: 4,
                  child: TextField(
                    controller: row.buyPrice,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: dense.copyWith(prefixText: r'$', hintText: '180'),
                    onChanged: (_) => changed(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Row(
              children: [
                SizedBox(width: 62, child: Text('Usas', style: label)),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: row.useQty,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    decoration: dense.copyWith(hintText: '250'),
                    onChanged: (_) => changed(),
                  ),
                ),
                const SizedBox(width: 6),
                _UnitPicker(
                  value: row.useUnit,
                  options: row.buyUnit.sameFamily,
                  onChanged: (u) {
                    row.useUnit = u;
                    changed();
                  },
                ),
                const SizedBox(width: 6),
                Text('=', style: label),
                const SizedBox(width: 6),
                Expanded(
                  flex: 4,
                  child: Text(
                    cost == null || (row.value.useQty <= 0 && row.value.buyPrice <= 0)
                        ? '\$—'
                        : moneyCents(cost),
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Pan.cacao,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// kg / g / L / ml / pza, en una cajita.
class _UnitPicker extends StatelessWidget {
  final CostUnit value;
  final List<CostUnit> options;
  final ValueChanged<CostUnit> onChanged;
  const _UnitPicker({required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    width: 68,
    padding: const EdgeInsets.only(left: 10, right: 2),
    decoration: BoxDecoration(
      color: Pan.papel,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE6D6BC)),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<CostUnit>(
        value: options.contains(value) ? value : options.first,
        isDense: true,
        isExpanded: true,
        borderRadius: BorderRadius.circular(12),
        icon: const Icon(Icons.expand_more_rounded, size: 18, color: Pan.canela),
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontWeight: FontWeight.w800, color: Pan.cacao),
        items: [for (final u in options) DropdownMenuItem(value: u, child: Text(u.label))],
        onChanged: (u) {
          if (u != null) onChanged(u);
        },
      ),
    ),
  );
}
