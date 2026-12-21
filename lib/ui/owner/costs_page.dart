import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/day_route.dart' show basePoint;
import '../../logic/insumos.dart';
import '../../logic/inventory.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';
import 'supply_editor.dart';

/// El recetario: los ingredientes de cada pan, cuánto usas y cuánto te cuesta hoy
/// (con el precio de tus últimas compras). Ver logic/costs.dart.
class RecipesTab extends StatelessWidget {
  final List<Product> products;
  final List<MarketExtra> extras;

  /// Con los precios de los insumos ([CostBook.withSupplies]).
  final CostBook costs;

  /// Para decir cuánto alcanza. Null = todavía no carga.
  final Inventory? inventory;
  final AppConfig config;
  final DateTime now;
  final EdgeInsets padding;
  const RecipesTab({
    super.key,
    required this.products,
    this.extras = const [],
    required this.costs,
    this.inventory,
    this.config = const AppConfig(),
    required this.now,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final withRecipe = products.where((p) => costs[p.id]?.recipe?.linked ?? false).length;
    final loose = costs.looseRecipes;
    Widget card(String id, String name, double price, {bool extra = false, bool loose = false}) {
      void edit() =>
          showCostEditor(context, id: id, name: name, price: price, costs: costs, extra: extra, loose: loose);
      return RecipeCard(
        key: ValueKey(id),
        name: name,
        price: loose ? null : price,
        cost: costs[id],
        costs: costs,
        inventory: inventory,
        extra: extra,
        onEdit: edit,
      );
    }

    final children = <Widget>[
      PanCard(
        color: Pan.harina,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('📖', style: TextStyle(fontSize: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tu recetario', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Toca un pan para ver sus ingredientes. El costo sale del precio de tu última compra '
                    'de cada insumo: si sube la mantequilla, aquí se mueve solo.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (products.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      withRecipe == products.length
                          ? 'Ya tienen receta todos tus panes ✓'
                          : 'Tienen receta $withRecipe de ${products.length} panes.',
                      style: theme.textTheme.bodySmall!.copyWith(
                        fontWeight: FontWeight.w800,
                        color: withRecipe == products.length ? Pan.salvia : Pan.caramelo,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      const SectionTitle('Tus panes'),
      if (products.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Todavía no tienes panes en el catálogo.', style: theme.textTheme.bodyMedium),
        ),
      for (final p in products) card(p.id, p.name, p.price),
      if (extras.isNotEmpty) ...[
        const SectionTitle('Solo en el mercadito'),
        for (final x in extras) card(x.id, x.name, x.price, extra: true),
      ],
      if (loose.isNotEmpty) ...[
        const SectionTitle('Otras recetas'),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          child: Text(
            'De panes que no están en tu catálogo. No bajan inventario.',
            style: theme.textTheme.bodySmall,
          ),
        ),
        for (final r in loose) card(r.id, r.name, 0, loose: true),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => showCostEditor(
            context,
            id: '$looseRecipePrefix${now.millisecondsSinceEpoch}',
            name: '',
            price: 0,
            costs: costs,
            loose: true,
          ),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Agregar otra receta'),
        ),
      ),
      const SectionTitle('Gasolina del reparto'),
      GasCostCard(costs: costs, config: config),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
        child: Text(
          'Lo que ya vendiste se queda con el costo que tenía ese día. '
          'Solo tú ves estos números; tus clientes no.',
          style: theme.textTheme.bodySmall,
        ),
      ),
    ];
    return ListView.builder(
      padding: padding,
      itemCount: children.length,
      itemBuilder: (context, i) => FadeSlideIn(index: i, child: children[i]),
    );
  }
}

/// Un pan del recetario: lo que cuesta y lo que te deja. Al tocarlo se abre la receta.
class RecipeCard extends StatefulWidget {
  final String name;

  /// A cuánto se vende. Null = no se vende (receta suelta).
  final double? price;
  final ItemCost? cost;
  final CostBook costs;
  final Inventory? inventory;
  final bool extra;
  final VoidCallback onEdit;

  /// Empieza abierto (para las capturas).
  final bool open;
  const RecipeCard({
    super.key,
    required this.name,
    this.price,
    this.cost,
    required this.costs,
    this.inventory,
    this.extra = false,
    required this.onEdit,
    this.open = false,
  });

  @override
  State<RecipeCard> createState() => _RecipeCardState();
}

class _RecipeCardState extends State<RecipeCard> {
  late bool _open = widget.open;

  /// Cuántas tandas se van a hacer: las cantidades se multiplican.
  int _batches = 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recipe = widget.cost?.recipe;
    final hasRecipe = recipe != null && recipe.ingredients.isNotEmpty;
    final c = widget.cost == null ? null : widget.costs.currentOf(widget.cost!.id);
    final price = widget.price;
    final left = c == null || price == null ? null : price - c;
    return PanCard(
      onTap: hasRecipe ? () => setState(() => _open = !_open) : widget.onEdit,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 36,
                child: Text(productArt(widget.name).$1, style: const TextStyle(fontSize: 24)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.name, style: theme.textTheme.titleSmall),
                    Text(
                      [
                        if (price != null) 'Lo vendes a ${moneyCents(price)}',
                        if (hasRecipe) 'tanda de ${recipe.pieces}',
                      ].join(' · '),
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
                    'Poner receta',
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
                    if (left != null)
                      Text(
                        left >= 0 ? 'Te deja ${moneyCents(left)}' : 'Pierdes ${moneyCents(-left)}',
                        style: theme.textTheme.bodySmall!.copyWith(
                          fontWeight: FontWeight.w800,
                          color: left >= 0 ? Pan.salvia : Pan.terracota,
                        ),
                      ),
                  ],
                ),
              const SizedBox(width: 2),
              AnimatedRotation(
                turns: _open && hasRecipe ? 0.25 : 0,
                duration: Motion.of(context, Motion.rapido),
                child: const Icon(Icons.chevron_right_rounded, color: Pan.canela),
              ),
            ],
          ),
          if (hasRecipe)
            ClipRect(
              child: AnimatedSize(
                duration: Motion.of(context, Motion.medio),
                curve: Motion.curva,
                alignment: Alignment.topCenter,
                child: _open ? _recipe(theme, recipe) : const SizedBox(width: double.infinity),
              ),
            ),
        ],
      ),
    );
  }

  Widget _recipe(ThemeData theme, Recipe r) {
    final book = widget.costs.supplies;
    final enough = widget.inventory?.enoughFor(r);
    final what = widget.extra ? 'vasos' : 'piezas';
    final missing = r.missingPrices(book);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 22),
        Row(
          children: [
            Expanded(
              child: Text(
                'Para ${r.pieces * _batches} $what',
                style: theme.textTheme.titleSmall!.copyWith(color: Pan.caramelo),
              ),
            ),
            for (final n in const [1, 2, 3])
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: ChoiceChip(
                  label: Text('×$n'),
                  tooltip: n == 1 ? '1 tanda' : '$n tandas',
                  visualDensity: VisualDensity.compact,
                  showCheckmark: false,
                  selected: _batches == n,
                  onSelected: (_) => setState(() => _batches = n),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        for (final i in r.ingredients)
          _RecipeLine(
            name: i.supplyId == null ? i.name : book?[i.supplyId!]?.name ?? i.name,
            qty: qtyLabel(i.useBase * _batches, i.useUnit),
            cost: i.costOn(book) == null ? null : i.costOn(book)! * _batches,
          ),
        if (r.extra > 0) _RecipeLine(name: 'Gas, luz y merma', cost: r.extra * _batches),
        const Divider(height: 16),
        _RecipeLine(
          name: _batches == 1 ? 'La tanda te cuesta' : 'Las $_batches tandas te cuestan',
          cost: r.batchCostOn(book) * _batches,
          bold: true,
        ),
        if (missing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Sin precio: ${missing.map((i) => i.name).join(', ')}. Tu costo real es más alto.',
              style: theme.textTheme.bodySmall!.copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
            ),
          ),
        if (enough != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Con lo que tienes te alcanza para ${plainNumber(enough.pieces)} $what. '
              'Lo primero que se acaba: ${enough.limit.name}.',
              style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: widget.onEdit,
            icon: const Icon(Icons.edit_rounded, size: 18),
            label: const Text('Cambiar receta'),
          ),
        ),
      ],
    );
  }
}

/// "Harina   1 kg   $25".
class _RecipeLine extends StatelessWidget {
  final String name;
  final String qty;
  final double? cost;
  final bool bold;
  const _RecipeLine({required this.name, this.qty = '', this.cost, this.bold = false});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(fontWeight: bold ? FontWeight.w800 : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(name, style: style)),
          const SizedBox(width: 8),
          Text(qty, style: style.copyWith(fontWeight: FontWeight.w800)),
          SizedBox(
            width: 76,
            child: Text(cost == null ? '—' : moneyCents(cost!), textAlign: TextAlign.right, style: style),
          ),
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

/// Hoja para poner la receta de un pan (o solo su costo).
Future<void> showCostEditor(
  BuildContext context, {
  required String id,
  required String name,
  required double price,
  required CostBook costs,
  bool extra = false,
  bool loose = false,
}) => showPanSheet<void>(
  context,
  (_) => CostEditor(
    id: id,
    name: name,
    price: price,
    costs: costs,
    extra: extra,
    loose: loose,
    now: DateTime.now(),
  ),
);

/// Un renglón de la receta mientras se edita.
class _IngredientRow {
  final Supply supply;
  final TextEditingController useQty;
  CostUnit useUnit;
  final Key key = UniqueKey();

  _IngredientRow(this.supply, {double use = 0, CostUnit? unit})
    : useQty = TextEditingController(text: use <= 0 ? '' : plainNumber(use, decimals: 3).replaceAll(',', '')),
      useUnit = unit ?? supply.unit;

  Ingredient value(SupplyBook book) =>
      Ingredient.of(supply, useQty: parseMoney(useQty.text) ?? 0, useUnit: useUnit, book: book);

  void dispose() => useQty.dispose();
}

class CostEditor extends StatefulWidget {
  final String id;
  final String name;
  final double price;
  final CostBook costs;
  final bool extra;

  /// Receta de un pan que no está en el catálogo: se le puede cambiar el nombre.
  final bool loose;
  final DateTime now;

  /// Empieza con la receta abierta (para las capturas).
  final bool openRecipe;
  const CostEditor({
    super.key,
    required this.id,
    required this.name,
    required this.price,
    this.costs = const CostBook(),
    this.extra = false,
    this.loose = false,
    required this.now,
    this.openRecipe = false,
  });

  @override
  State<CostEditor> createState() => _CostEditorState();
}

class _CostEditorState extends State<CostEditor> {
  late final ItemCost? _current = widget.costs[widget.id];

  /// Lo que cuesta hoy, antes de cambiar nada.
  late final double? _oldCost = widget.costs.currentOf(widget.id);

  /// El catálogo, con los insumos que se van agregando desde aquí.
  late SupplyBook _book = widget.costs.supplies ?? SupplyBook.empty;

  /// Insumos de una receta vieja (de la calculadora, antes del inventario): se
  /// agregan al catálogo al guardar.
  final _drafts = <String, Supply>{};
  final _rows = <_IngredientRow>[];
  late final _name = TextEditingController(text: widget.name);
  final _cost = TextEditingController();
  final _pieces = TextEditingController();
  final _extra = TextEditingController();
  late bool _recipeOpen = widget.openRecipe || widget.loose || (_current?.recipe != null) || _oldCost == null;

  /// El costo lo escribió el dueño: ya no sigue a la receta.
  bool _manual = false;

  /// Cambiar el costo: desde hoy (false) o para todo lo vendido (true).
  bool _everything = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_oldCost != null) _cost.text = _oldCost.toStringAsFixed(2);
    final r = _current?.recipe;
    if (r != null) {
      _load(r);
      final per = _recipe.perPieceOn(_book);
      _manual = _oldCost != null && !_current!.live && (per == null || (per - _oldCost).abs() >= 0.01);
    } else {
      _manual = _oldCost != null;
    }
    _name.addListener(_refresh);
  }

  /// Llena la hoja con una receta. Lo que no era del catálogo se busca por nombre
  /// y, si no está, se prepara para agregarse.
  void _load(Recipe r) {
    _pieces.text = r.pieces > 0 ? '${r.pieces}' : '';
    _extra.text = r.extra > 0 ? _plain(r.extra) : '';
    for (final i in r.ingredients) {
      final id = i.supplyId ?? slugOf(i.name);
      if (id.isEmpty) continue;
      var s = _book[id];
      if (s == null) {
        s = Supply(
          id: id,
          name: i.name,
          unit: i.buyUnit.small,
          packSize: i.buyQty * i.buyUnit.factor,
          prices: [if (i.buyPrice > 0) ManualPrice(price: i.buyPrice, content: i.buyQty * i.buyUnit.factor)],
        );
        _drafts[id] = s;
        _addToBook(s);
      }
      _rows.add(_IngredientRow(s, use: i.useQty, unit: i.useUnit));
    }
  }

  void _addToBook(Supply s) =>
      _book = SupplyBook(supplies: [..._book.supplies.values, s], purchases: _book.purchases);

  @override
  void dispose() {
    for (final c in [_name, _cost, _pieces, _extra]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _refresh() => setState(() {});

  Recipe get _recipe => Recipe(
    pieces: int.tryParse(_pieces.text.trim()) ?? 0,
    ingredients: [for (final r in _rows) r.value(_book)],
    extra: parseMoney(_extra.text) ?? 0,
  );

  /// Cuando cambia la receta, el costo por pieza se pone solo.
  void _recipeChanged() {
    final per = _recipe.perPieceOn(_book);
    if (per != null) {
      _manual = false;
      _cost.text = per.toStringAsFixed(2);
    }
    setState(() {});
  }

  Future<void> _addRow() async {
    final s = await showSupplyPicker(context, book: _book);
    if (s == null || !mounted) return;
    if (_book[s.id] == null) _addToBook(s);
    setState(() => _rows.add(_IngredientRow(s)));
  }

  void _removeRow(_IngredientRow r) {
    setState(() => _rows.remove(r));
    r.dispose();
    _recipeChanged();
  }

  void _copyFrom(ItemCost other) {
    _load(other.recipe!);
    _recipeChanged();
  }

  double? get _value => parseMoney(_cost.text);

  String get _title => widget.loose ? _name.text.trim() : widget.name;

  Future<void> _save() async {
    final v = _value;
    if (v == null || _title.isEmpty) return;
    setState(() => _busy = true);
    final recipe = _recipe;
    final empty = recipe.ingredients.isEmpty;
    final base = _current ?? ItemCost(id: widget.id, name: _title);
    final next = base.withCost(
      double.parse(v.toStringAsFixed(2)),
      today: dateKey(widget.now),
      everything: _everything,
      name: _title,
      recipe: recipe,
      follow: !_manual && recipe.perPieceOn(_book) != null,
    );
    final saved = ItemCost(
      id: next.id,
      name: next.name,
      history: next.history,
      recipe: empty ? null : recipe,
    );
    final messenger = ScaffoldMessenger.of(context);
    final used = {for (final r in _rows) r.supply.id};
    // Sin await: se guarda aunque no haya señal y se sube después.
    unawaited(
      Future.wait([
        for (final d in _drafts.values)
          if (used.contains(d.id)) Repo.instance.saveSupply(d),
        Repo.instance.saveItemCost(saved),
      ]).catchError((Object e) {
        messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar ($e)')));
        return const <void>[];
      }),
    );
    HapticFeedback.mediumImpact();
    if (!mounted) return;
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text('Listo: $_title cuesta ${moneyCents(v)} ✓')));
  }

  Future<void> _remove() async {
    final messenger = ScaffoldMessenger.of(context);
    unawaited(Repo.instance.removeItemCost(widget.id).catchError((Object _) {}));
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(widget.loose ? 'Se quitó la receta de $_title' : 'Se quitó el costo de $_title'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final v = _value;
    final typed = _cost.text.trim().isNotEmpty;
    final old = _oldCost;
    final changed = old != null && v != null && (v - old).abs() >= 0.005 && !widget.loose;
    final left = v == null || widget.loose ? null : widget.price - v;
    final unit = widget.extra ? 'cada uno' : 'por pieza';
    final per = _recipe.perPieceOn(_book);
    return SheetBody(
      children: [
        if (widget.loose)
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nombre del pan', hintText: 'Concha'),
          )
        else ...[
          Row(
            children: [
              Text(productArt(widget.name).$1, style: const TextStyle(fontSize: 28)),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.name, style: theme.textTheme.headlineSmall)),
            ],
          ),
          const SizedBox(height: 2),
          Text('Lo vendes a ${moneyCents(widget.price)} $unit.', style: theme.textTheme.bodyMedium),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _cost,
          onChanged: (_) => setState(() => _manual = true),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.,$ ]')),
            LengthLimitingTextInputFormatter(9),
          ],
          style: theme.textTheme.headlineSmall,
          decoration: InputDecoration(
            labelText: widget.extra ? '¿Cuánto te cuesta cada uno?' : '¿Cuánto te cuesta hacer una pieza?',
            prefixText: r'$ ',
            helperText: per != null && !_manual
                ? 'Sale de la receta y se mueve solo con tus compras.'
                : widget.extra
                ? 'Café, vaso, tapa, azúcar, crema…'
                : 'Insumos: harina, mantequilla, relleno, huevo, la bolsa…',
            helperMaxLines: 2,
            errorText: typed && v == null ? 'Escribe una cantidad, por ejemplo 9.50' : null,
          ),
        ),
        if (_manual && per != null && v != null && (per - v).abs() >= 0.01) ...[
          const SizedBox(height: 10),
          SheetNote(
            'Con este costo puesto a mano, tus compras ya no lo mueven. '
            'Según la receta son ${moneyCents(per)}.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _recipeChanged, child: const Text('Usar el de la receta')),
          ),
        ],
        if (left != null) ...[
          const SizedBox(height: 10),
          _ProfitPreview(price: widget.price, cost: v!, unit: unit),
        ],
        const SizedBox(height: 14),
        _RecipeHeader(open: _recipeOpen, onTap: () => setState(() => _recipeOpen = !_recipeOpen)),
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
          onPressed: v == null || _title.isEmpty ? null : _save,
        ),
        if (_current != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton(
              onPressed: _remove,
              child: Text(
                widget.loose
                    ? 'Quitar esta receta'
                    : _current.recipe == null
                    ? 'Quitar el costo'
                    : 'Quitar el costo y la receta',
              ),
            ),
          ),
      ],
    );
  }

  Widget _recipeEditor(ThemeData theme) {
    final r = _recipe;
    final per = r.perPieceOn(_book);
    final others = [
      for (final i in widget.costs.items.values)
        if (i.id != widget.id && (i.recipe?.ingredients.isNotEmpty ?? false)) i,
    ];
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
              child: NumberField(
                controller: _pieces,
                whole: true,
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
            book: _book,
            isNew: _drafts.containsKey(row.supply.id),
            onChanged: _recipeChanged,
            onRemove: () => _removeRow(row),
          ),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: _addRow,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Agregar insumo'),
            ),
            if (_rows.isEmpty && others.isNotEmpty)
              PopupMenuButton<ItemCost>(
                tooltip: 'Copiar los ingredientes de otro pan',
                onSelected: _copyFrom,
                itemBuilder: (context) => [
                  for (final i in others) PopupMenuItem(value: i, child: Text(i.name)),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: Text(
                    'Copiar de otra receta',
                    style: theme.textTheme.labelLarge!.copyWith(color: Pan.caramelo),
                  ),
                ),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text('Gas, luz y merma de la tanda', style: theme.textTheme.bodyMedium)),
            SizedBox(
              width: 110,
              child: NumberField(
                controller: _extra,
                decoration: denseField.copyWith(prefixText: r'$ ', hintText: '0'),
                onChanged: (_) => _recipeChanged(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(14)),
          child: Text(
            per != null
                ? 'La tanda te cuesta ${moneyCents(r.batchCostOn(_book))} ÷ ${r.pieces} = ${moneyCents(per)} $unitShort'
                : r.pieces <= 0
                ? 'Pon cuántas ${widget.extra ? 'vasos' : 'piezas'} salen y lo que usas: el costo se saca solo.'
                : 'Agrega lo que lleva y cuánto usas: el costo se saca solo.',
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
          const Text('📖', style: TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Receta: lo que lleva una tanda', style: Theme.of(context).textTheme.titleSmall),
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

/// Un insumo de la receta: "Mantequilla · $180 · Barra 1 kg — Usas 250 g = $45".
class _IngredientEditor extends StatelessWidget {
  final _IngredientRow row;
  final SupplyBook book;

  /// Todavía no está en el inventario: se agrega al guardar.
  final bool isNew;
  final VoidCallback onChanged;
  final VoidCallback onRemove;
  const _IngredientEditor({
    super.key,
    required this.row,
    required this.book,
    this.isNew = false,
    required this.onChanged,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cost = row.value(book).costOn(book);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 2, 10),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row.supply.name, style: theme.textTheme.titleSmall),
                    Text(
                      '${supplyPriceLabel(book, row.supply)}${isNew ? ' · se agrega a tus insumos' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Quitar ${row.supply.name}',
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline_rounded, color: Pan.canela),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Row(
              children: [
                Text('Usas', style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 84,
                  child: NumberField(
                    controller: row.useQty,
                    textAlign: TextAlign.center,
                    decoration: denseField.copyWith(hintText: '250'),
                    onChanged: (_) => onChanged(),
                  ),
                ),
                const SizedBox(width: 6),
                UnitPicker(
                  value: row.useUnit,
                  options: row.supply.unit.sameFamily,
                  onChanged: (u) {
                    row.useUnit = u;
                    onChanged();
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    cost == null || cost <= 0 ? r'$—' : '= ${moneyCents(cost)}',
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
