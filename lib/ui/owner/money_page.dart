import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/money.dart';
import '../../logic/sales.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'money_editor.dart';
import 'purchases_page.dart';
import 'sales_page.dart' show BarRow, openSales, periodSubtitle, periodTitle;
import 'supplies_page.dart' show openSupplies;
import 'supply_editor.dart' show showPanSheet;
import 'supply_loader.dart';

/// Pestaña "Dinero": todo lo que entra y sale, de la panadería y personal, en un
/// solo lugar. Junta lo anotado a mano, las compras de insumos y el pan cobrado
/// (ver logic/money.dart). El botón "Anotar" abre la hoja rápida.
class MoneyPage extends StatefulWidget {
  const MoneyPage({super.key});

  @override
  State<MoneyPage> createState() => _MoneyPageState();
}

class _MoneyPageState extends State<MoneyPage> {
  /// Se recuerdan mientras la app está abierta.
  static SalesRange _lastRange = SalesRange.mes;
  static MoneyScope? _lastScope;

  final _repo = Repo.instance;
  late SalesPeriod _period = SalesPeriod.containing(_lastRange, DateTime.now());
  MoneyScope? _scope = _lastScope;

  late final Stream<List<Movement>> _movements = _repo.movements();
  late Stream<List<BakeryOrder>> _orders;
  late Stream<List<MarketSale>> _sales;

  @override
  void initState() {
    super.initState();
    _read();
  }

  /// Solo los pedidos y ventas del periodo, para no gastar lecturas.
  void _read() {
    _orders = _repo.ordersBetween(_period.from, _period.to);
    _sales = _repo.marketSalesBetween(_period.from, _period.to).handleError((_) {});
  }

  void _setPeriod(SalesPeriod p) {
    if (p == _period) return;
    _lastRange = p.range;
    setState(() {
      _period = p;
      _read();
    });
  }

  void _setScope(MoneyScope? s) {
    _lastScope = s;
    setState(() => _scope = s);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return StreamBuilder<List<Movement>>(
      stream: _movements,
      builder: (context, mSnap) => SupplyLoader(
        builder: (context, supplies) {
          final history = mSnap.data ?? const <Movement>[];
          final ready = supplies != null && (mSnap.hasData || mSnap.hasError);
          return Scaffold(
            floatingActionButton: !ready
                ? null
                : FloatingActionButton.extended(
                    heroTag: 'anotar-dinero',
                    onPressed: () => unawaited(
                      showMoneyEditor(
                        context,
                        book: supplies.book,
                        costs: supplies.costs,
                        history: history,
                        scope: _scope,
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Anotar'),
                  ),
            body: Column(
              children: [
                MaxWidth(
                  maxWidth: Ancho.lectura,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                    child: Column(
                      children: [
                        MoneySegments<MoneyScope?>(
                          value: _scope,
                          expand: true,
                          options: {null: 'Todo', for (final s in MoneyScope.values) s: moneyScopeLabels[s]!},
                          onChanged: _setScope,
                        ),
                        PeriodBar(period: _period, now: now, onChanged: _setPeriod),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: !ready
                      ? const SkeletonList(count: 3)
                      : StreamBuilder<List<BakeryOrder>>(
                          key: ValueKey(_period),
                          stream: _orders,
                          builder: (context, oSnap) => StreamBuilder<List<MarketSale>>(
                            stream: _sales,
                            builder: (context, sSnap) {
                              if (oSnap.hasError) {
                                return EmptyState(title: 'No cargó tu dinero', message: '${oSnap.error}');
                              }
                              if (!oSnap.hasData) return const SkeletonList(count: 3);
                              return MoneyBody(
                                key: ValueKey((_period, _scope)),
                                period: _period,
                                scope: _scope,
                                movements: history,
                                error: mSnap.error,
                                book: supplies.book,
                                costs: supplies.costs,
                                orders: oSnap.data!,
                                sales: sSnap.data ?? const [],
                                onScope: _setScope,
                                now: now,
                              );
                            },
                          ),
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

/// ‹ Diciembre 2026 › — al tocar el título se escoge semana, mes o año.
class PeriodBar extends StatelessWidget {
  final SalesPeriod period;
  final DateTime now;
  final ValueChanged<SalesPeriod> onChanged;
  const PeriodBar({super.key, required this.period, required this.now, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final next = period.shift(1);
    final sub = periodSubtitle(period, now);
    return Row(
      children: [
        IconButton(
          tooltip: 'Antes',
          onPressed: () => onChanged(period.shift(-1)),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Center(
            child: PopupMenuButton<SalesRange>(
              tooltip: 'Ver por semana, mes o año',
              initialValue: period.range,
              onSelected: (r) => onChanged(SalesPeriod.containing(r, now)),
              itemBuilder: (_) => [
                for (final e in salesRangeLabels.entries)
                  PopupMenuItem(value: e.key, child: Text('Por ${e.value.toLowerCase()}')),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Column(
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: AnimatedCount(periodTitle(period, now), style: theme.textTheme.titleLarge),
                        ),
                        const Icon(Icons.arrow_drop_down_rounded, color: Pan.canela),
                      ],
                    ),
                    if (sub.isNotEmpty) Text(sub, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Después',
          onPressed: next.isFuture(now) ? null : () => onChanged(next),
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

/// Lo de un periodo (separado para poder probarlo y para las capturas).
class MoneyBody extends StatelessWidget {
  final SalesPeriod period;
  final MoneyScope? scope;
  final List<Movement> movements;

  /// No se pudieron leer los movimientos (falta publicar las reglas, o no hay señal).
  final Object? error;
  final SupplyBook book;
  final CostBook costs;
  final List<BakeryOrder> orders;
  final List<MarketSale> sales;
  final ValueChanged<MoneyScope?>? onScope;
  final DateTime now;
  const MoneyBody({
    super.key,
    required this.period,
    this.scope,
    this.movements = const [],
    this.error,
    required this.book,
    this.costs = const CostBook(),
    this.orders = const [],
    this.sales = const [],
    this.onScope,
    required this.now,
  });

  /// Tocar un renglón abre lo que es: lo anotado y las compras se corrigen; el pan
  /// cobrado lleva a Ventas.
  void _open(BuildContext context, MoneyRow r) {
    if (r.movement case final m?) {
      unawaited(showMoneyEditor(context, book: book, costs: costs, history: movements, current: m));
    } else if (r.purchase case final p?) {
      unawaited(showPurchaseEditor(context, book: book, costs: costs, current: p));
    } else {
      unawaited(openSales(context));
    }
  }

  /// La lista de una categoría, o de todo lo que entró o salió.
  void _list(BuildContext context, String title, List<MoneyRow> rows) => unawaited(
    showPanSheet<void>(
      context,
      (sheet) => _RowsSheet(
        title: title,
        rows: rows,
        book: book,
        scope: scope,
        onTap: (r) {
          Navigator.pop(sheet);
          _open(context, r);
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = MoneyStats.compute(
      period: period,
      scope: scope,
      movements: movements,
      book: book,
      orders: orders,
      sales: sales,
    );
    final expenses = s.byCategory(MoneyKind.gasto);
    final today = dateKey(now), yesterday = dateKey(DateTime(now.year, now.month, now.day - 1));
    String dayName(String d) => d == today
        ? 'Hoy'
        : d == yesterday
        ? 'Ayer'
        : capitalize(dayLabel(d));
    final children = <Widget>[
      if (error != null) const _RulesNote(),
      _HeroCard(
        stats: s,
        onScope: onScope,
        onIn: () => _list(context, 'Lo que entró', [
          for (final r in s.rows)
            if (r.kind == MoneyKind.ingreso) r,
        ]),
        onOut: () => _list(context, 'Lo que salió', [
          for (final r in s.rows)
            if (r.kind == MoneyKind.gasto) r,
        ]),
      ),
      if (scope != MoneyScope.personal)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Wrap(
            spacing: 8,
            children: [
              ActionChip(label: const Text('📈 Ventas y ganancia'), onPressed: () => openSales(context)),
              ActionChip(label: const Text('📦 Insumos'), onPressed: () => openSupplies(context)),
            ],
          ),
        ),
      if (expenses.isNotEmpty)
        PanCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('En qué se va', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              for (final c in expenses.take(6))
                Semantics(
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _list(context, c.category, [
                      for (final r in s.rows)
                        if (r.kind == MoneyKind.gasto && r.category == c.category) r,
                    ]),
                    child: BarRow(
                      leading: Text(
                        categoryEmoji(c.category, MoneyKind.gasto),
                        style: const TextStyle(fontSize: 18),
                      ),
                      title: c.category,
                      value: moneyCents(c.total),
                      valueNote: '${(c.total / s.expense * 100).round()}%',
                      fraction: c.total / expenses.first.total,
                    ),
                  ),
                ),
              if (expenses.length > 6)
                Text(
                  'y ${moneyCents(expenses.skip(6).fold(0, (a, c) => a + c.total))} en otras '
                  '${expenses.length - 6} categorías',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      if (s.rows.isEmpty)
        EmptyState(
          title: 'Nada anotado todavía',
          message: scope == MoneyScope.personal
              ? 'Toca "Anotar" y escribe, por ejemplo, "gasolina 500". Aquí va lo tuyo, aparte de la panadería.'
              : 'Toca "Anotar" y escribe, por ejemplo, "gasolina 500". El pan que cobras y tus compras '
                    'de insumos salen aquí solos.',
        ),
      for (final d in s.days) ...[
        SectionTitle(
          dayName(d.date),
          trailing: Text(
            signedMoney(d.net),
            style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800, color: Pan.canela),
          ),
        ),
        PanCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final (i, r) in d.rows.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                MoneyRowTile(row: r, book: book, scope: scope, onTap: () => _open(context, r)),
              ],
            ],
          ),
        ),
      ],
      if (s.rows.isNotEmpty && scope != MoneyScope.personal)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
          child: Text(
            'Aquí ves el dinero que entró y salió. Lo que ganas con cada pan está en Ventas.',
            style: theme.textTheme.bodySmall,
          ),
        ),
    ];
    return ReadableList(
      // Abajo cabe el botón "Anotar" sin tapar el último renglón.
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      builder: (context, pad) => ListView.builder(
        padding: pad,
        itemCount: children.length,
        itemBuilder: (context, i) => FadeSlideIn(index: i, child: children[i]),
      ),
    );
  }
}

/// Lo que ve el dueño si todavía no se publican las reglas de los movimientos.
class _RulesNote extends StatelessWidget {
  const _RulesNote();

  @override
  Widget build(BuildContext context) => PanCard(
    color: const Color(0xFFF8E0DA),
    child: Text(
      'No se pudo leer lo que has anotado. Falta publicar los permisos en Firebase (el comando de '
      'Cloud Shell que viene en el PR), o no hay señal.',
      style: Theme.of(context).textTheme.bodyMedium,
    ),
  );
}

/// "Te quedó", lo que entró y salió, y cuánto es de cada quien.
class _HeroCard extends StatelessWidget {
  final MoneyStats stats;
  final ValueChanged<MoneyScope?>? onScope;
  final VoidCallback onIn;
  final VoidCallback onOut;
  const _HeroCard({required this.stats, this.onScope, required this.onIn, required this.onOut});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = stats;
    final bold = theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800);
    Widget tile(String label, double value, Color color, VoidCallback tap) => Expanded(
      child: Pressable(
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: Pan.papel, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  money(value),
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PanCard(
      gradient: const LinearGradient(
        colors: [Pan.mielClara, Pan.harina],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.net < 0 ? 'Salió más de lo que entró' : 'Te quedó', style: theme.textTheme.bodySmall),
          AnimatedCount(
            s.net < 0 ? '−${money(-s.net)}' : money(s.net),
            alignment: Alignment.centerLeft,
            style: const TextStyle(fontSize: 40, height: 1.15, fontWeight: FontWeight.w800, color: Pan.cacao),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              tile('Entró', s.income, moneyInColor, onIn),
              const SizedBox(width: 10),
              tile('Salió', s.expense, moneyOutColor, onOut),
            ],
          ),
          if (s.scope == null) ...[
            const SizedBox(height: 8),
            for (final who in MoneyScope.values)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onScope == null ? null : () => onScope!(who),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${moneyScopeEmoji[who]}  ${moneyScopeLabels[who]}',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      Text(signedMoney(s.netOf(who)), style: bold),
                    ],
                  ),
                ),
              ),
          ],
          if (s.unpaidCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '⏳  Falta cobrar ${s.unpaidCount} ${s.unpaidCount == 1 ? 'pedido' : 'pedidos'}',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  Text(moneyCents(s.unpaid), style: bold),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Un renglón de la lista.
class MoneyRowTile extends StatelessWidget {
  final MoneyRow row;
  final SupplyBook book;

  /// Si se está viendo solo Panadería o Personal, no se repite en cada renglón.
  final MoneyScope? scope;
  final bool showDate;
  final VoidCallback onTap;
  const MoneyRowTile({
    super.key,
    required this.row,
    required this.book,
    this.scope,
    this.showDate = false,
    required this.onTap,
  });

  static String _count(int n, String one, String many) => '$n ${n == 1 ? one : many} · se anota solo';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = row;
    final p = r.purchase;
    final (emoji, detail) = switch (r.source) {
      MoneySource.pedidos => ('🥐', _count(r.count, 'pedido', 'pedidos')),
      MoneySource.mercadito => ('🛍️', _count(r.count, 'venta', 'ventas')),
      MoneySource.compra => (
        '📦',
        p == null || p.qty <= 0
            ? suppliesCategory
            : '+${qtyLabel(p.qty, book[p.supplyId]?.unit ?? CostUnit.g)} a tu inventario',
      ),
      MoneySource.anotado => (
        categoryEmoji(r.category, r.kind),
        [if (r.title != r.category) r.category, if (scope == null) moneyScopeLabels[r.scope]!].join(' · '),
      ),
    };
    final sub = [if (showDate) shortDate(r.date), if (detail.isNotEmpty) detail].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 16, 10),
        child: Row(
          children: [
            SizedBox(width: 34, child: Text(emoji, style: const TextStyle(fontSize: 21))),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (sub.isNotEmpty) Text(sub, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              signedMoney(r.signed),
              style: theme.textTheme.bodyMedium!.copyWith(
                fontWeight: FontWeight.w800,
                color: r.kind == MoneyKind.ingreso ? moneyInColor : Pan.cacao,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hoja con los renglones de una categoría (o de todo lo que entró o salió).
class _RowsSheet extends StatelessWidget {
  final String title;
  final List<MoneyRow> rows;
  final SupplyBook book;
  final MoneyScope? scope;
  final void Function(MoneyRow) onTap;
  const _RowsSheet({
    required this.title,
    required this.rows,
    required this.book,
    this.scope,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Expanded(child: Text(title, style: theme.textTheme.headlineSmall)),
                  Text(
                    moneyCents(rows.fold(0.0, (s, r) => s + r.amount)),
                    style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo),
                  ),
                ],
              ),
            ),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                child: Text('Nada por aquí en este periodo.', style: theme.textTheme.bodyMedium),
              ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (_, i) => MoneyRowTile(
                  row: rows[i],
                  book: book,
                  scope: scope,
                  showDate: true,
                  onTap: () => onTap(rows[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
