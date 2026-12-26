import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/inventory.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'costs_page.dart';
import 'purchases_page.dart';
import 'supply_count_page.dart';
import 'supply_editor.dart';
import 'supply_import_page.dart';
import 'supply_loader.dart';
import 'waste_sheet.dart';

enum SupplyTab { inventario, recetario, compras }

const _tabLabels = {
  SupplyTab.inventario: 'Inventario',
  SupplyTab.recetario: 'Recetario',
  SupplyTab.compras: 'Compras',
};

/// Abre Insumos y recetas.
Future<void> openSupplies(BuildContext context, {SupplyTab tab = SupplyTab.inventario}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SuppliesPage(tab: tab)));

/// Abre el recetario (lo que te cuesta cada pan).
Future<void> openCosts(BuildContext context) => openSupplies(context, tab: SupplyTab.recetario);

/// Lo que ve el dueño si todavía no se publican las reglas de los insumos.
const _rulesMessage =
    'Falta publicar los permisos en Firebase (el comando de Cloud Shell que viene en el PR), o no hay señal.';

/// Insumos y recetas: lo que tienes, lo que lleva cada pan y lo que compras.
/// Junta el catálogo de insumos con lo vendido (ver logic/inventory.dart).
class SuppliesPage extends StatefulWidget {
  final SupplyTab tab;
  const SuppliesPage({super.key, this.tab = SupplyTab.inventario});

  @override
  State<SuppliesPage> createState() => _SuppliesPageState();
}

class _SuppliesPageState extends State<SuppliesPage> {
  late SupplyTab _tab = widget.tab;
  final _repo = Repo.instance;
  late final Stream<List<Product>> _products = _repo.products();
  late final Stream<List<MarketExtra>> _extras = _repo.marketExtras().handleError((_) {});
  late final Stream<AppConfig> _config = _repo.ownerConfig().handleError((_) {});
  late final Stream<List<Market>> _markets = _repo.recentMarkets(limit: 4).handleError((_) {});

  /// Solo se leen pedidos y ventas desde el conteo más viejo.
  String? _from;
  late Stream<List<BakeryOrder>> _orders;
  late Stream<List<MarketSale>> _sales;

  void _readFrom(String from) {
    if (from == _from) return;
    _from = from;
    _orders = _repo.ordersFrom(from);
    _sales = _repo.marketSalesBetween(from, '9999').handleError((_) {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Insumos y recetas')),
    body: Column(
      children: [
        MaxWidth(
          maxWidth: Ancho.lectura,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SupplyTabs(value: _tab, onChanged: (t) => setState(() => _tab = t)),
          ),
        ),
        Expanded(
          child: SupplyLoader(
            builder: (context, data) {
              if (data == null) return const SkeletonList(count: 4);
              final now = DateTime.now();
              _readFrom(Inventory.readFrom(data.book, now));
              return StreamBuilder<List<Product>>(
                stream: _products,
                builder: (context, pSnap) => StreamBuilder<List<MarketExtra>>(
                  stream: _extras,
                  builder: (context, xSnap) => StreamBuilder<AppConfig>(
                    stream: _config,
                    builder: (context, cSnap) => StreamBuilder<List<Market>>(
                      stream: _markets,
                      builder: (context, mSnap) => StreamBuilder<List<BakeryOrder>>(
                        stream: _orders,
                        builder: (context, oSnap) => StreamBuilder<List<MarketSale>>(
                          stream: _sales,
                          builder: (context, sSnap) {
                            if (oSnap.hasError) {
                              return EmptyState(title: 'No cargó tu inventario', message: '${oSnap.error}');
                            }
                            if (!pSnap.hasData || !oSnap.hasData) return const SkeletonList(count: 4);
                            return SuppliesBody(
                              tab: _tab,
                              onTab: (t) => setState(() => _tab = t),
                              data: data,
                              products: pSnap.data!,
                              extras: xSnap.data ?? const [],
                              config: cSnap.data ?? const AppConfig(),
                              markets: mSnap.data ?? const [],
                              orders: oSnap.data!,
                              sales: sSnap.data ?? const [],
                              now: now,
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

/// Inventario / Recetario / Compras.
class SupplyTabs extends StatelessWidget {
  final SupplyTab value;
  final ValueChanged<SupplyTab> onChanged;
  const SupplyTabs({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        for (final t in SupplyTab.values)
          Expanded(
            child: Semantics(
              button: true,
              selected: t == value,
              child: Pressable(
                onTap: () => onChanged(t),
                haptic: true,
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.rapido),
                  curve: Motion.curva,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: t == value ? Pan.papel : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: t == value
                        ? const [BoxShadow(color: Color(0x147A4A12), blurRadius: 8, offset: Offset(0, 2))]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _tabLabels[t]!,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: t == value ? Pan.caramelo : Pan.canela,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Lo de cada pestaña (separado para poder probarlo y para las capturas).
class SuppliesBody extends StatelessWidget {
  final SupplyTab tab;
  final ValueChanged<SupplyTab> onTab;
  final SupplyData data;
  final List<Product> products;
  final List<MarketExtra> extras;
  final AppConfig config;

  /// Los últimos mercaditos, el más nuevo primero.
  final List<Market> markets;
  final List<BakeryOrder> orders;
  final List<MarketSale> sales;
  final DateTime now;
  const SuppliesBody({
    super.key,
    required this.tab,
    required this.onTab,
    required this.data,
    this.products = const [],
    this.extras = const [],
    this.config = const AppConfig(),
    this.markets = const [],
    this.orders = const [],
    this.sales = const [],
    required this.now,
  });

  Inventory get _inventory => Inventory.compute(
    book: data.book,
    costs: data.costs,
    orders: orders,
    sales: sales,
    openMarket: markets.where((m) => m.open).firstOrNull,
    waste: data.waste,
    now: now,
  );

  @override
  Widget build(BuildContext context) {
    final inv = _inventory;
    return ReadableList(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      builder: (context, pad) => switch (tab) {
        SupplyTab.inventario => _InventoryTab(
          inventory: inv,
          error: data.error,
          padding: pad,
          onCount: ([id]) => _count(context, inv, id),
          onBuy: ([s]) => _buy(context, s),
          onWaste: () => _waste(context),
          onImport: () => _import(context),
          onRecipes: () => onTab(SupplyTab.recetario),
          onOpen: (s) => _open(context, inv, s),
        ),
        SupplyTab.recetario => RecipesTab(
          products: products,
          extras: extras,
          costs: data.costs,
          inventory: inv,
          config: config,
          now: now,
          padding: pad,
        ),
        SupplyTab.compras => PurchasesTab(
          book: data.book,
          onAdd: () => _buy(context),
          onTap: (p) => showPurchaseEditor(context, book: data.book, costs: data.costs, current: p),
          padding: pad,
        ),
      },
    );
  }

  void _count(BuildContext context, Inventory inv, String? only) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SupplyCountPage(
          inventory: inv,
          ahead: bakeAheadDays(orders, now),
          only: only,
          now: DateTime.now(),
        ),
      ),
    ),
  );

  void _buy(BuildContext context, [Supply? s]) =>
      unawaited(showPurchaseEditor(context, book: data.book, costs: data.costs, supply: s));

  void _import(BuildContext context) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SupplyImportPage(book: data.book, costs: data.costs, products: products),
      ),
    ),
  );

  void _waste(BuildContext context) {
    final names = {for (final p in products) p.id: p.name, for (final x in extras) x.id: x.name};
    // Lo que sobró del último mercadito cerrado (de los últimos 3 días).
    final cut = dateKey(DateTime(now.year, now.month, now.day - 3));
    final last = markets
        .where((m) => !m.open && m.date.compareTo(cut) >= 0 && data.waste.every((w) => w.marketId != m.id))
        .firstOrNull;
    unawaited(
      showPanSheet<void>(
        context,
        (_) => WasteSheet(
          breads: [
            for (final e in names.entries)
              if (data.costs[e.key]?.recipe?.linked ?? false) (id: e.key, name: e.value),
          ],
          waste: data.waste,
          leftover: last == null ? null : (market: last, left: marketLeftovers(last, sales)),
          now: now,
        ),
      ),
    );
  }

  void _open(BuildContext context, Inventory inv, SupplyStock s) => unawaited(
    showPanSheet<void>(
      context,
      (sheet) => SupplyDetail(
        stock: s,
        inventory: inv,
        onCount: () {
          Navigator.pop(sheet);
          _count(context, inv, s.supply.id);
        },
        onBuy: () {
          Navigator.pop(sheet);
          _buy(context, s.supply);
        },
        onEdit: () {
          Navigator.pop(sheet);
          unawaited(
            showSupplyEditor(
              context,
              book: data.book,
              current: s.supply,
              usedBy: [for (final r in recipesWith(data.costs, s.supply.id)) r.name],
            ),
          );
        },
      ),
    ),
  );
}

/// Las recetas que llevan un insumo.
List<ItemCost> recipesWith(CostBook costs, String supplyId) => [
  for (final i in costs.items.values)
    if (i.recipe?.ingredients.any((g) => g.supplyId == supplyId) ?? false) i,
];

/// "Se acabó", "Faltan 1.2 kg"… con su color. Null si está bien.
({String text, Color color})? supplyStatusLabel(SupplyStock s) => switch (s.status) {
  SupplyStatus.sinContar => (text: 'Sin contar', color: Pan.canela),
  SupplyStatus.seAcabo => (text: 'Se acabó', color: Pan.terracota),
  SupplyStatus.noAlcanza => (text: 'Faltan ${qtyLabel(s.short, s.supply.unit)}', color: Pan.terracota),
  SupplyStatus.poco => (text: 'Queda poco', color: Pan.caramelo),
  SupplyStatus.bien => null,
};

class _InventoryTab extends StatelessWidget {
  final Inventory inventory;
  final Object? error;
  final EdgeInsets padding;
  final void Function([String? id]) onCount;
  final void Function([Supply? s]) onBuy;
  final VoidCallback onWaste;
  final VoidCallback onImport;
  final VoidCallback onRecipes;
  final void Function(SupplyStock) onOpen;
  const _InventoryTab({
    required this.inventory,
    this.error,
    this.padding = EdgeInsets.zero,
    required this.onCount,
    required this.onBuy,
    required this.onWaste,
    required this.onImport,
    required this.onRecipes,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inv = inventory;
    if (error != null && inv.items.isEmpty) {
      return ListView(
        padding: padding,
        children: const [EmptyState(title: 'No cargaron tus insumos', message: _rulesMessage)],
      );
    }
    if (inv.items.isEmpty) {
      return ListView(
        padding: padding,
        children: [
          const EmptyState(
            title: 'Aquí va tu inventario',
            message:
                'Lo que tienes de harina, margarina, chocolate, bolsas… Sube cuando anotas una compra '
                'y baja solo con cada pan que sale, según tu receta.',
          ),
          const SizedBox(height: 8),
          HoneyButton(label: 'Traer datos de mi hoja', icon: Icons.download_rounded, onPressed: onImport),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: () => showSupplyEditor(context, book: inv.book),
              child: const Text('O agregar un insumo a mano'),
            ),
          ),
        ],
      );
    }
    final counted = inv.countedItems;
    final buy = inv.toBuy;
    final noRecipe = inv.withoutRecipe;
    final children = <Widget>[
      PanCard(
        gradient: const LinearGradient(
          colors: [Pan.mielClara, Pan.harina],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (counted == 0) ...[
              Text('Cuenta una vez lo que tienes', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Ya están tus ${inv.items.length} insumos con su precio. Falta saber cuánto hay de cada uno; '
                'de ahí en adelante la app lleva la cuenta.',
                style: theme.textTheme.bodyMedium,
              ),
            ] else ...[
              Text('Tienes en insumos', style: theme.textTheme.bodySmall),
              AnimatedCount(
                money(inv.value),
                alignment: Alignment.centerLeft,
                style: const TextStyle(
                  fontSize: 34,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  color: Pan.cacao,
                ),
              ),
              Text(
                counted == inv.items.length
                    ? 'A los precios de tus últimas compras.'
                    : 'De los $counted que ya contaste; te faltan ${inv.items.length - counted}.',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onBuy,
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text('Compra'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onCount,
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label: const Text('Contar'),
                  ),
                ),
              ],
            ),
            if (counted > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: onWaste, child: const Text('Anotar pan que no se vendió')),
              ),
          ],
        ),
      ),
      if (buy.isNotEmpty) ...[
        const SectionTitle('Por comprar'),
        _group([for (final s in buy) _SupplyRow(stock: s, book: inv.book, onTap: () => onOpen(s))]),
      ],
      if (noRecipe.isNotEmpty)
        PanCard(
          color: const Color(0xFFF8E1DC),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '⚠️ Sin receta: ${noRecipe.entries.map((e) => '${e.key} (${e.value})').join(', ')}. '
                'Salieron, pero no bajaron insumos.',
                style: theme.textTheme.bodySmall!.copyWith(color: Pan.terracota, fontWeight: FontWeight.w700),
              ),
              TextButton(onPressed: onRecipes, child: const Text('Poner receta')),
            ],
          ),
        ),
      for (final c in inv.book.categories) ...[
        SectionTitle(c.isEmpty ? 'Otros' : c),
        _group([
          for (final s in inv.items)
            if (s.supply.category.trim() == c) _SupplyRow(stock: s, book: inv.book, onTap: () => onOpen(s)),
        ]),
      ],
      const SizedBox(height: 6),
      Wrap(
        children: [
          TextButton.icon(
            onPressed: () => showSupplyEditor(context, book: inv.book),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Agregar insumo'),
          ),
          TextButton(onPressed: onImport, child: const Text('Traer datos de mi hoja')),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Text(
          'Cada pan baja sus insumos una vez, cuando sale: al marcar el pedido como entregado o al venderlo '
          'o regalarlo en la caja del mercadito.',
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

  static Widget _group(List<Widget> rows) => PanCard(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      children: [
        for (final (i, r) in rows.indexed) ...[
          if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
          r,
        ],
      ],
    ),
  );
}

class _SupplyRow extends StatelessWidget {
  final SupplyStock stock;
  final SupplyBook book;
  final VoidCallback onTap;
  const _SupplyRow({required this.stock, required this.book, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = stock;
    final label = supplyStatusLabel(s);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.supply.name, style: theme.textTheme.titleSmall),
                  Text(supplyPriceLabel(book, s.supply), style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (s.isCounted)
                  Text(
                    qtyLabel(s.shown, s.supply.unit),
                    style: theme.textTheme.titleMedium!.copyWith(
                      color: s.needsBuying ? label!.color : Pan.cacao,
                    ),
                  ),
                if (label != null)
                  Text(
                    label.text,
                    style: theme.textTheme.bodySmall!.copyWith(
                      fontWeight: FontWeight.w800,
                      color: label.color,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Un insumo por dentro: de dónde sale lo que queda, su precio y quién lo usa.
class SupplyDetail extends StatelessWidget {
  final SupplyStock stock;
  final Inventory inventory;
  final VoidCallback onCount;
  final VoidCallback onBuy;
  final VoidCallback onEdit;
  const SupplyDetail({
    super.key,
    required this.stock,
    required this.inventory,
    required this.onCount,
    required this.onBuy,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = stock.supply;
    final book = inventory.book;
    final count = s.count;
    final left = stock.left;
    final label = supplyStatusLabel(stock);
    final move = priceMove(book.lastChangeOf(s.id));
    final bought = book.purchasesOf(s.id);
    final recipes = recipesWith(inventory.costs, s.id);
    Widget line(String text, String value, {bool bold = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium!.copyWith(fontWeight: bold ? FontWeight.w800 : null),
            ),
          ),
          const SizedBox(width: 8),
          Text(value, style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800)),
        ],
      ),
    );
    final breads = stock.usedBy.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return SheetBody(
      children: [
        Text(s.name, style: theme.textTheme.headlineSmall),
        if (count == null)
          Text('Todavía no lo cuentas.', style: theme.textTheme.bodyMedium)
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                qtyLabel(stock.shown, s.unit),
                style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: Pan.cacao),
              ),
              const SizedBox(width: 10),
              if (label != null)
                Text(label.text, style: theme.textTheme.titleSmall!.copyWith(color: label.color)),
            ],
          ),
        const SizedBox(height: 10),
        if (count != null) ...[
          line('Contaste (${shortDate(count.date)})', qtyLabel(stock.counted, s.unit)),
          if (stock.bought > 0) line('Compraste después', '+${qtyLabel(stock.bought, s.unit)}'),
          if (stock.used > 0) line('Se fue en pan', '−${qtyLabel(stock.used, s.unit)}'),
          for (final e in breads.take(4))
            Padding(
              padding: const EdgeInsets.only(left: 14, bottom: 2),
              child: Text(
                '${inventory.costs[e.key]?.name ?? 'Pan'}: ${qtyLabel(e.value, s.unit)}',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (left! < -0.5)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SheetNote(
                'Según las recetas ya usaste ${qtyLabel(-left, s.unit)} de más. '
                'Seguro falta anotar una compra o toca volver a contar.',
              ),
            ),
        ],
        if (stock.pending > 0) line('Lo que falta entregar ocupa', qtyLabel(stock.pending, s.unit)),
        const Divider(height: 22),
        line('Precio de hoy', '${supplyPriceLabel(book, s)}${move == null ? '' : ' ${move.text}'}'),
        for (final p in bought.take(3))
          Padding(
            padding: const EdgeInsets.only(left: 14, bottom: 2),
            child: Text(
              '${shortDate(p.date)}: ${qtyLabel(p.qty, s.unit)} por ${moneyCents(p.total)}'
              '${p.store.isEmpty ? '' : ' en ${p.store}'}',
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (recipes.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            'Lo llevan: ${[for (final r in recipes) '${r.name} (${qtyLabel(r.recipe!.usePerPiece[s.id] ?? 0, s.unit)} por pieza)'].join(', ')}.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: FilledButton(onPressed: onBuy, child: const Text('Anotar compra')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(onPressed: onCount, child: const Text('Contar')),
            ),
          ],
        ),
        TextButton(onPressed: onEdit, child: const Text('Cambiar nombre, precio o aviso')),
      ],
    );
  }
}

/// Tarjeta de insumos en Ventas: lo que tienes y lo que hay que comprar.
class SuppliesCard extends StatelessWidget {
  final Inventory inventory;
  const SuppliesCard({super.key, required this.inventory});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inv = inventory;
    if (inv.items.isEmpty) {
      return PanCard(
        color: Pan.harina,
        onTap: () => openSupplies(context),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('🧺', style: TextStyle(fontSize: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Lleva aquí tus insumos', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Lo que tienes, tu recetario y tus compras. El inventario baja solo con lo que vendes.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Empezar →',
                    style: TextStyle(fontWeight: FontWeight.w800, color: Pan.caramelo),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final buy = inv.toBuy;
    final counted = inv.countedItems;
    return PanCard(
      onTap: () => openSupplies(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Tus insumos', style: theme.textTheme.titleMedium)),
              if (counted > 0)
                Text(money(inv.value), style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo)),
              const Icon(Icons.chevron_right_rounded, color: Pan.canela),
            ],
          ),
          const SizedBox(height: 4),
          if (counted == 0)
            Text('Falta contar lo que tienes para empezar la cuenta.', style: theme.textTheme.bodyMedium)
          else if (buy.isEmpty)
            Text('No falta nada para lo que tienes por entregar ✓', style: theme.textTheme.bodyMedium)
          else ...[
            for (final s in buy.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.supply.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      supplyStatusLabel(s)!.text,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        fontWeight: FontWeight.w800,
                        color: supplyStatusLabel(s)!.color,
                      ),
                    ),
                  ],
                ),
              ),
            if (buy.length > 4) Text('y ${buy.length - 4} más por comprar', style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final t in SupplyTab.values)
                ActionChip(
                  label: Text(_tabLabels[t]!),
                  onPressed: () => openSupplies(context, tab: t),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
