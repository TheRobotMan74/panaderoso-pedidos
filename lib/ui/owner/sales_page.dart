import 'dart:math' as math;

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/inventory.dart';
import '../../logic/sales.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';
import 'history_page.dart';
import 'supplies_page.dart';
import 'supply_loader.dart';

/// Colores de la gráfica (revisados para daltonismo y contraste sobre el papel
/// de las tarjetas): a domicilio en caramelo, mercadito en azul.
abstract final class SalesColors {
  static const domicilio = Color(0xFFC9790A);
  static const mercadito = Color(0xFF2F7DB8);
  static const rejilla = Color(0xFFEFE3CF);
  static const eje = Color(0xFFD6C2A4);
  static const sube = Pan.salvia;
  static const baja = Pan.terracota;

  /// Barra de la ganancia real (insumos | gasolina | lo que te quedó), validada
  /// para daltonismo junto con los otros dos sobre el papel de las tarjetas.
  static const insumos = domicilio;
  static const gasolina = mercadito;
  static const ganancia = Color(0xFF56902F);
}

const _weekdayNames = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
const _weekdayPlural = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábados', 'domingos'];
const _weekdayLetters = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
const _monthLetters = ['E', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];

String _plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';

String _pct(double f) => '${(f * 100).round()}%';

/// "$1,250", o "$12.5k" cuando no cabe.
String moneyShort(num v) {
  if (v.abs() < 10000) return money(v);
  final k = v / 1000;
  return '\$${k.toStringAsFixed(k == k.roundToDouble() || k >= 100 ? 0 : 1)}k';
}

/// "Esta semana", "Semana pasada", "Diciembre 2026", "2026"…
String periodTitle(SalesPeriod p, DateTime now) {
  final cur = SalesPeriod.containing(p.range, now);
  return switch (p.range) {
    SalesRange.semana =>
      p == cur
          ? 'Esta semana'
          : p == cur.shift(-1)
          ? 'Semana pasada'
          : 'Semana del ${p.start.day}',
    SalesRange.mes => capitalize(DateFormat('MMMM y', 'es_MX').format(p.start)),
    SalesRange.anio => '${p.start.year}',
  };
}

/// "30 nov – 6 dic", "Este mes", "Este año"…
String periodSubtitle(SalesPeriod p, DateTime now) {
  final cur = SalesPeriod.containing(p.range, now);
  String d(DateTime x) => DateFormat('d MMM', 'es_MX').format(x).replaceAll('.', '');
  return switch (p.range) {
    SalesRange.semana => '${d(p.start)} – ${d(p.last)}${p.start.year != now.year ? ' ${p.start.year}' : ''}',
    SalesRange.mes => p == cur ? 'Este mes' : (p == cur.shift(-1) ? 'Mes pasado' : ''),
    SalesRange.anio => p == cur ? 'Este año' : (p == cur.shift(-1) ? 'Año pasado' : ''),
  };
}

/// "la semana pasada", "el mes pasado"… (+ "a estas alturas" si se compara a la mitad).
String comparedTo(SalesPeriod prev) {
  final base = switch (prev.range) {
    SalesRange.semana => 'la semana pasada',
    SalesRange.mes => 'el mes pasado',
    SalesRange.anio => 'el año pasado',
  };
  return prev.isPartial ? '$base a estas alturas' : base;
}

/// "▲ 23% más que la semana pasada". Null si no hay con qué comparar.
({String arrow, String text, int sign})? changeLabel(SalesStats now, SalesStats before) {
  final f = salesChange(now.total, before.total);
  if (f == null) return null;
  final vs = comparedTo(before.period);
  if (f.abs() < 0.005) return (arrow: '=', text: 'Igual que $vs', sign: 0);
  return f > 0
      ? (arrow: '▲', text: '${_pct(f)} más que $vs', sign: 1)
      : (arrow: '▼', text: '${_pct(-f)} menos que $vs', sign: -1);
}

/// Etiqueta de una barrita para leerla completa.
String bucketTitle(SalesBucket b, SalesRange range) => range == SalesRange.anio
    ? capitalize(DateFormat('MMMM y', 'es_MX').format(b.start))
    : capitalize(DateFormat("EEEE d 'de' MMMM", 'es_MX').format(b.start));

String bucketDetail(SalesBucket b) {
  if (b.total == 0) return 'Sin ventas';
  final parts = [
    money(b.total),
    _plural(b.pieces, 'pieza', 'piezas'),
    if (b.orders > 0) _plural(b.orders, 'pedido', 'pedidos'),
  ];
  var s = parts.join(' · ');
  if (b.market > 0 && b.delivery > 0) {
    s += '\nA domicilio ${money(b.delivery)} · Mercadito ${money(b.market)}';
  } else if (b.market > 0) {
    s += '\n${_plural(b.marketSales, 'venta', 'ventas')} en el mercadito';
  }
  return s;
}

/// Frases cortas con lo más importante del periodo (máximo [max]).
List<String> salesInsights(SalesStats s, {int max = 4, ProfitStats? profit}) {
  final out = <String>[];
  final range = s.period.range;
  if (s.unmarked > 0) {
    out.add(
      'Hay ${_plural(s.unmarked, 'pedido', 'pedidos')} de días que ya pasaron sin marcar como '
      'entregado${s.unmarked == 1 ? '' : 's'}: no cuenta${s.unmarked == 1 ? '' : 'n'} en tus ventas '
      'hasta que lo${s.unmarked == 1 ? '' : 's'} marques en el Historial.',
    );
  }
  final best = s.bestBucket;
  final withSales = s.buckets.where((b) => b.total > 0).length;
  if (best != null && withSales >= 2) {
    out.add(
      range == SalesRange.anio
          ? 'Tu mejor mes fue ${DateFormat('MMMM', 'es_MX').format(best.start)}: ${money(best.total)}.'
          : 'Tu mejor día fue el ${DateFormat("EEEE d 'de' MMMM", 'es_MX').format(best.start)}: '
                '${money(best.total)} (${_plural(best.pieces, 'pieza', 'piezas')}).',
    );
  }
  final bread = s.products.where((p) => !p.extra).toList();
  final breadPieces = bread.fold(0, (a, p) => a + p.pieces);
  if (bread.length >= 2 && breadPieces > 0) {
    final top = bread.first;
    out.add(
      'El pan que más sale es ${top.name}: ${_pct(top.pieces / breadPieces)} de las piezas '
      '(${top.pieces} de $breadPieces).',
    );
  }
  // Con costos: cuál pan deja más por pieza y cuál menos.
  final known = [
    for (final p in profit?.products ?? const <ProductProfit>[])
      if (p.known && !p.extra && p.profitPerPiece != null) p,
  ]..sort((a, b) => b.profitPerPiece!.compareTo(a.profitPerPiece!));
  if (known.length >= 2 && (known.first.profitPerPiece! - known.last.profitPerPiece!) >= 1) {
    out.add(
      'Por pieza, ${known.first.name} es el que más te deja (${moneyCents(known.first.profitPerPiece!)}) '
      'y ${known.last.name} el que menos (${moneyCents(known.last.profitPerPiece!)}).',
    );
  }
  final strong = s.strongDays;
  if (range != SalesRange.semana && strong.length >= 2 && strong.last.average > 0) {
    final hi = strong.first, lo = strong.last;
    final r = hi.average / lo.average;
    if (r >= 1.25) {
      final how = r >= 1.95
          ? (r < 2.05 ? 'el doble' : '${r.toStringAsFixed(1)} veces lo')
          : '${_pct(r - 1)} más';
      out.add(
        'Los ${_weekdayPlural[hi.weekday - 1]} vendes en promedio $how que los '
        '${_weekdayPlural[lo.weekday - 1]} (${money(hi.average)} contra ${money(lo.average)} por día).',
      );
    }
  }
  final st = s.marketSellThrough;
  if (st != null) {
    // Lo regalado también salió (no sobró), pero no se vendió.
    final regalo = s.marketGifts > 0 ? ' (con ${s.marketGifts} que regalaste)' : '';
    out.add(
      s.marketLeft == 0
          ? 'En el mercadito salió todo lo que llevaste$regalo 🎉 La próxima puedes llevar más.'
          : 'En el mercadito salió el ${_pct(st)} de lo que llevaste$regalo; '
                'sobr${s.marketLeft == 1 ? 'ó' : 'aron'} ${_plural(s.marketLeft, 'pieza', 'piezas')}.',
    );
  }
  final nuevos = s.newCustomers;
  final volvieron = s.customers.length - nuevos;
  if (nuevos > 0) {
    out.add(
      '${nuevos == 1 ? 'Llegó 1 cliente nuevo' : 'Llegaron $nuevos clientes nuevos'} 🎉'
      '${volvieron > 0 ? ' y ${volvieron == 1 ? '1 volvió' : '$volvieron volvieron'} a pedir.' : ''}',
    );
  }
  return out.take(max).toList();
}

/// Ventas: cómo va el negocio por semana, mes o año, comparado con el periodo
/// anterior. Junta pedidos (de la app y a mano) y mercadito. Ver logic/sales.dart.
class SalesPage extends StatefulWidget {
  const SalesPage({super.key});

  @override
  State<SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends State<SalesPage> {
  /// Se recuerda mientras la app está abierta (si veías el mes, vuelves al mes).
  static SalesRange _lastRange = SalesRange.semana;

  late SalesPeriod _period = SalesPeriod.containing(_lastRange, DateTime.now());

  // Todo de una vez: cambiar de semana o de mes es instantáneo y sin gastar lecturas.
  late final Stream<List<BakeryOrder>> _orders = Repo.instance.allOrders();
  late final Stream<List<MarketSale>> _sales = Repo.instance.allMarketSales().handleError((_) {});
  late final Stream<List<Market>> _markets = Repo.instance.allMarkets().handleError((_) {});
  late final Stream<AppConfig> _config = Repo.instance.ownerConfig().handleError((_) {});

  void _setRange(SalesRange r) {
    if (r == _period.range) return;
    _lastRange = r;
    setState(() => _period = SalesPeriod.containing(r, DateTime.now()));
  }

  void _go(int delta) => setState(() => _period = _period.shift(delta));

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final canNext = !_period.shift(1).isFuture(now);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ventas'),
        actions: [
          IconButton(
            tooltip: 'Insumos y recetas',
            onPressed: () => openSupplies(context),
            icon: const Icon(Icons.inventory_2_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          MaxWidth(
            maxWidth: Ancho.lectura,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: Column(
                children: [
                  RangePills(value: _period.range, onChanged: _setRange),
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Antes',
                        onPressed: () => _go(-1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            AnimatedCount(
                              periodTitle(_period, now),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            Text(periodSubtitle(_period, now), style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Después',
                        onPressed: canNext ? () => _go(1) : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<BakeryOrder>>(
              stream: _orders,
              builder: (context, oSnap) => StreamBuilder<List<MarketSale>>(
                stream: _sales,
                builder: (context, sSnap) => StreamBuilder<List<Market>>(
                  stream: _markets,
                  builder: (context, mSnap) => SupplyLoader(
                    builder: (context, supplies) => StreamBuilder<AppConfig>(
                      stream: _config,
                      builder: (context, aSnap) {
                        if (oSnap.hasError) {
                          return EmptyState(title: 'No cargaron las ventas', message: '${oSnap.error}');
                        }
                        if (!oSnap.hasData) return const SkeletonList(count: 3);
                        return SalesBody(
                          key: ValueKey(_period),
                          period: _period,
                          orders: oSnap.data!,
                          sales: sSnap.data ?? const [],
                          markets: mSnap.data ?? const [],
                          costs: supplies?.costs,
                          inventory: supplies == null || supplies.error != null
                              ? null
                              : Inventory.compute(
                                  book: supplies.book,
                                  costs: supplies.costs,
                                  orders: oSnap.data!,
                                  sales: sSnap.data ?? const [],
                                  openMarket: mSnap.data?.where((m) => m.open).firstOrNull,
                                  waste: supplies.waste,
                                  now: now,
                                ),
                          config: aSnap.data ?? const AppConfig(),
                          now: now,
                        );
                      },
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
}

/// Las tarjetas de un periodo (separado para poder probarlo y para las capturas).
class SalesBody extends StatelessWidget {
  final SalesPeriod period;
  final List<BakeryOrder> orders;
  final List<MarketSale> sales;
  final List<Market> markets;

  /// Lo que cuesta hacer cada pan. Null = todavía no carga (no se enseña la ganancia).
  final CostBook? costs;

  /// Los insumos que quedan. Null = todavía no cargan (o falta publicar las reglas).
  final Inventory? inventory;

  /// Para la gasolina: punto de salida y precio por km.
  final AppConfig config;
  final DateTime now;
  const SalesBody({
    super.key,
    required this.period,
    required this.orders,
    this.sales = const [],
    this.markets = const [],
    this.costs,
    this.inventory,
    this.config = const AppConfig(),
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final s = SalesStats.compute(period: period, orders: orders, sales: sales, markets: markets, now: now);
    final prev = SalesStats.compute(
      period: period.previousToDate(now),
      orders: orders,
      sales: sales,
      markets: markets,
      now: now,
    );
    if (s.isEmpty && s.upcomingCount == 0 && s.unmarked == 0) {
      return EmptyState(
        title: period.isFuture(now) ? 'Todavía no empieza' : 'Sin ventas ${_inThis(period, now)}',
        message:
            'Cuando entregues pedidos o vendas en el mercadito, aquí ves cuánto llevas, '
            'qué pan sale más y quiénes son tus mejores clientes.',
        action: inventory == null
            ? null
            : TextButton(onPressed: () => openSupplies(context), child: const Text('Ver mis insumos')),
      );
    }
    final c = costs;
    final profit = c == null || c.isEmpty
        ? null
        : ProfitStats.compute(period: period, orders: orders, sales: sales, costs: c, cfg: config);
    final profitBefore = profit == null
        ? null
        : ProfitStats.compute(
            period: period.previousToDate(now),
            orders: orders,
            sales: sales,
            costs: c!,
            cfg: config,
          );
    final insights = salesInsights(s, profit: profit);
    final children = <Widget>[
      _HeroCard(stats: s, before: prev),
      if (s.total > 0 && c != null)
        profit == null ? const ProfitInvite() : ProfitCard(profit: profit, before: profitBefore),
      if (inventory != null) SuppliesCard(inventory: inventory!),
      if (insights.isNotEmpty) _InsightsCard(lines: insights),
      if (s.total > 0) _ChartCard(stats: s, now: now),
      if (s.total > 0) _MoneyCard(stats: s),
      if (s.products.isNotEmpty) _ProductsCard(stats: s),
      if (profit != null && profit.products.any((p) => p.known)) ProductProfitCard(profit: profit),
      if (period.range != SalesRange.semana && s.strongDays.length >= 2) _WeekdaysCard(stats: s),
      if (s.hours.length >= 2) _HoursCard(stats: s),
      if (s.customers.isNotEmpty) _CustomersCard(stats: s),
      if (s.marketSales > 0 || s.markets > 0) _MarketCard(stats: s),
    ];
    return ReadableList(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      builder: (context, pad) => ListView.builder(
        padding: pad,
        itemCount: children.length,
        itemBuilder: (context, i) => FadeSlideIn(index: i, child: children[i]),
      ),
    );
  }
}

String _inThis(SalesPeriod p, DateTime now) {
  final cur = p.isCurrent(now);
  return switch (p.range) {
    SalesRange.semana => cur ? 'esta semana' : 'esa semana',
    SalesRange.mes => cur ? 'este mes' : 'ese mes',
    SalesRange.anio => cur ? 'este año' : 'ese año',
  };
}

/// Semana / Mes / Año.
class RangePills extends StatelessWidget {
  final SalesRange value;
  final ValueChanged<SalesRange> onChanged;
  const RangePills({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        for (final r in SalesRange.values)
          Expanded(
            child: Semantics(
              button: true,
              selected: r == value,
              child: Pressable(
                onTap: () => onChanged(r),
                haptic: true,
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.rapido),
                  curve: Motion.curva,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: r == value ? Pan.papel : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: r == value
                        ? const [BoxShadow(color: Color(0x147A4A12), blurRadius: 8, offset: Offset(0, 2))]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    salesRangeLabels[r]!,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: r == value ? Pan.caramelo : Pan.canela,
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

/// Lo vendido en grande, la comparación y los números clave.
class _HeroCard extends StatelessWidget {
  final SalesStats stats;
  final SalesStats before;
  const _HeroCard({required this.stats, required this.before});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final change = changeLabel(s, before);
    final newOnes = s.newCustomers;
    return PanCard(
      gradient: const LinearGradient(
        colors: [Pan.mielClara, Pan.harina],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vendiste', style: theme.textTheme.bodySmall),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: s.total),
            duration: Motion.of(context, const Duration(milliseconds: 700)),
            curve: Motion.curva,
            builder: (context, v, _) => Text(
              money(v),
              style: const TextStyle(
                fontSize: 40,
                height: 1.15,
                fontWeight: FontWeight.w800,
                color: Pan.cacao,
              ),
            ),
          ),
          if (change != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${change.arrow} ',
                      style: TextStyle(
                        color: switch (change.sign) {
                          1 => SalesColors.sube,
                          -1 => SalesColors.baja,
                          _ => Pan.canela,
                        },
                      ),
                    ),
                    TextSpan(text: change.text),
                  ],
                ),
                style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) {
              final w = (c.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: w,
                    child: _Tile(emoji: '🥐', label: 'Piezas', value: '${s.pieces}'),
                  ),
                  SizedBox(
                    width: w,
                    child: _Tile(
                      emoji: '🧾',
                      label: 'Pedidos',
                      value: '${s.orders}',
                      note: s.marketSales > 0 ? '+${s.marketSales} mercadito' : null,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: s.orders > 0
                        ? _Tile(emoji: '🛍️', label: 'Por pedido', value: money(s.averageOrder))
                        : _Tile(emoji: '📅', label: 'Por día', value: money(s.averagePerDay)),
                  ),
                  SizedBox(
                    width: w,
                    child: _Tile(
                      emoji: '👥',
                      label: 'Clientes',
                      value: '${s.customers.length}',
                      note: newOnes == 0
                          ? null
                          : newOnes == s.customers.length
                          ? (newOnes == 1 ? 'nuevo' : 'todos nuevos')
                          : '+$newOnes ${newOnes == 1 ? 'nuevo' : 'nuevos'}',
                    ),
                  ),
                ],
              );
            },
          ),
          if (s.upcomingCount > 0) ...[
            const SizedBox(height: 12),
            _Line(
              emoji: '📦',
              label:
                  'Por entregar: ${_plural(s.upcomingCount, 'pedido', 'pedidos')} '
                  '(${_plural(s.upcomingPieces, 'pieza', 'piezas')})',
              value: money(s.upcoming),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final String emoji;
  final String label;
  final String value;

  /// Junto al número, chiquito ("+2 nuevos").
  final String? note;
  const _Tile({required this.emoji, required this.label, required this.value, this.note});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(color: Pan.papel, borderRadius: BorderRadius.circular(16)),
    child: Row(
      children: [
        Text(emoji, style: const TextStyle(fontSize: 20)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: value),
                      if (note != null)
                        TextSpan(
                          text: '  $note',
                          style: const TextStyle(fontSize: 13, color: Pan.salvia),
                        ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Pan.cacao),
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  final String emoji;
  final String label;
  final String value;
  final Color? color;
  const _Line({required this.emoji, required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!.copyWith(color: color);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 26, child: Text(emoji, style: const TextStyle(fontSize: 15))),
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 8),
          Text(value, style: style.copyWith(fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  final String text;
  final String? subtitle;
  final Widget? trailing;
  const _CardTitle(this.text, {this.subtitle, this.trailing});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: theme.textTheme.titleMedium),
                if (subtitle != null) Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _InsightsCard extends StatelessWidget {
  final List<String> lines;
  const _InsightsCard({required this.lines});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardTitle('Lo que dicen tus números'),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Text('💡', style: TextStyle(fontSize: 15)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(l, style: theme.textTheme.bodyMedium)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Ventas por día (semana y mes) o por mes (año), en barritas.
/// Tocar (o deslizar sobre) una barrita enseña su detalle.
class _ChartCard extends StatefulWidget {
  final SalesStats stats;
  final DateTime now;
  const _ChartCard({required this.stats, required this.now});

  @override
  State<_ChartCard> createState() => _ChartCardState();
}

class _ChartCardState extends State<_ChartCard> {
  int? _selected;
  bool _list = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.stats;
    final range = s.period.range;
    final theme = Theme.of(context);
    final both = s.market > 0;
    final buckets = s.buckets;
    final todayIdx = buckets.indexWhere(
      (b) => range == SalesRange.anio
          ? b.start.year == widget.now.year && b.start.month == widget.now.month
          : dateKey(b.start) == dateKey(widget.now),
    );
    final labels = <String?>[
      for (final (i, b) in buckets.indexed)
        switch (range) {
          SalesRange.semana => '${_weekdayLetters[i]}\n${b.start.day}',
          SalesRange.mes => (b.start.day - 1) % 7 == 0 ? '${b.start.day}' : null,
          SalesRange.anio => _monthLetters[b.start.month - 1],
        },
    ];
    final sel = _selected;
    final best = s.bestBucket;
    final selectedBucket = sel == null ? null : buckets[sel];
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(range == SalesRange.anio ? 'Ventas por mes' : 'Ventas por día'),
          if (both)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _Key(color: SalesColors.domicilio, label: 'A domicilio'),
                  _Key(color: SalesColors.mercadito, label: 'Mercadito'),
                ],
              ),
            ),
          // Detalle de la barrita tocada (alto fijo para que nada brinque).
          SizedBox(
            height: 62,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.rapido),
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              child: selectedBucket != null
                  ? Column(
                      key: ValueKey(sel),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bucketTitle(selectedBucket, range),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          bucketDetail(selectedBucket),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ],
                    )
                  : Align(
                      key: const ValueKey('nada'),
                      alignment: Alignment.topLeft,
                      child: Text(
                        'Toca una barrita para ver el detalle.'
                        '${best == null ? '' : '\nLa más alta: ${bucketTitle(best, range).toLowerCase()} · ${money(best.total)}'}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
            ),
          ),
          Semantics(
            label: best == null
                ? 'Gráfica de ventas'
                : 'Gráfica de ventas. Lo más alto: ${bucketTitle(best, range)}, ${money(best.total)}',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _pick(context, d.localPosition.dx, toggle: true),
              onHorizontalDragUpdate: (d) => _pick(context, d.localPosition.dx),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: Motion.of(context, Motion.lento),
                curve: Motion.curva,
                builder: (context, t, _) => CustomPaint(
                  size: Size(double.infinity, range == SalesRange.semana ? 196 : 186),
                  painter: SalesBarsPainter(
                    buckets: buckets,
                    labels: labels,
                    selected: sel,
                    today: todayIdx < 0 ? null : todayIdx,
                    progress: t,
                    twoLineLabels: range == SalesRange.semana,
                  ),
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _list = !_list),
              child: Text(_list ? 'Ocultar lista' : 'Ver en lista'),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: Motion.of(context, Motion.medio),
              curve: Motion.curva,
              alignment: Alignment.topCenter,
              child: !_list
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      children: [
                        for (final b in buckets.reversed)
                          if (b.total > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(bucketTitle(b, range), style: theme.textTheme.bodyMedium),
                                  ),
                                  Text(_plural(b.pieces, 'pza', 'pzas'), style: theme.textTheme.bodySmall),
                                  const SizedBox(width: 12),
                                  SizedBox(
                                    width: 76,
                                    child: Text(
                                      money(b.total),
                                      textAlign: TextAlign.right,
                                      style: theme.textTheme.bodyMedium!.copyWith(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _pick(BuildContext context, double dx, {bool toggle = false}) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    // El área de la gráfica es el ancho de la tarjeta menos su relleno (16 a cada lado).
    final width = box.size.width - 32;
    final i = SalesBarsPainter.indexAt(dx, width, widget.stats.buckets.length);
    if (i == null) return;
    setState(() => _selected = toggle && _selected == i ? null : i);
  }
}

class _Key extends StatelessWidget {
  final Color color;
  final String label;
  const _Key({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700)),
    ],
  );
}

/// Dibuja las barritas (apiladas: a domicilio abajo, mercadito arriba), dos
/// rayitas de referencia y las etiquetas. Todo en un solo dibujo: es ligero
/// hasta en celulares sencillos.
class SalesBarsPainter extends CustomPainter {
  final List<SalesBucket> buckets;
  final List<String?> labels;
  final int? selected;
  final int? today;
  final double progress;
  final bool twoLineLabels;

  SalesBarsPainter({
    required this.buckets,
    required this.labels,
    this.selected,
    this.today,
    this.progress = 1,
    this.twoLineLabels = false,
  });

  static const left = 48.0;
  static const top = 20.0;

  double get bottom => twoLineLabels ? 32 : 20;

  /// Qué barrita queda bajo [dx] (o null si es la parte de las etiquetas).
  static int? indexAt(double dx, double width, int count) {
    if (count == 0 || dx < left - 8) return null;
    final slot = (width - left) / count;
    return ((dx - left) / slot).floor().clamp(0, count - 1);
  }

  /// Un tope "redondo" arriba del valor más alto: 1,250 → 1,500; 3,800 → 4,000.
  static double niceCeil(double v) {
    if (v <= 0) return 100;
    final mag = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
    for (final step in const [1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]) {
      if (step * mag >= v) return step * mag;
    }
    return 10 * mag;
  }

  TextPainter _text(String s, {bool bold = false, Color color = Pan.canela, double size = 11}) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        fontFamily: 'Nunito',
        fontSize: size,
        height: 1.15,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
        color: color,
      ),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = buckets.length;
    if (n == 0) return;
    final plotW = size.width - left;
    final plotH = size.height - top - bottom;
    final base = top + plotH;
    final maxV = buckets.fold(0.0, (m, b) => math.max(m, b.total));
    final nice = niceCeil(maxV);

    // Rayitas de referencia (a la mitad y arriba) y la línea de abajo.
    final grid = Paint()
      ..color = SalesColors.rejilla
      ..strokeWidth = 1;
    for (final f in const [0.5, 1.0]) {
      final y = (top + plotH * (1 - f)).roundToDouble() + 0.5;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), grid);
      final tp = _text(moneyShort(nice * f));
      tp.paint(canvas, Offset(left - 8 - tp.width, y - tp.height / 2));
    }
    canvas.drawLine(
      Offset(left, base + 0.5),
      Offset(size.width, base + 0.5),
      Paint()
        ..color = SalesColors.eje
        ..strokeWidth = 1,
    );

    final slot = plotW / n;
    final w = math.min(24.0, math.max(3.0, slot * 0.62));
    final r = math.min(4.0, w / 2);
    final dPaint = Paint();
    final mPaint = Paint();
    int? labelled = selected;
    if (labelled == null) {
      // Sin nada tocado, solo se rotula la más alta.
      var best = -1.0;
      for (var i = 0; i < n; i++) {
        if (buckets[i].total > best && buckets[i].total > 0) {
          best = buckets[i].total;
          labelled = i;
        }
      }
    }
    for (var i = 0; i < n; i++) {
      final b = buckets[i];
      final cx = left + slot * (i + 0.5);
      final dim = selected != null && selected != i;
      dPaint.color = SalesColors.domicilio.withValues(alpha: dim ? 0.35 : 1);
      mPaint.color = SalesColors.mercadito.withValues(alpha: dim ? 0.35 : 1);
      var hD = b.delivery <= 0 ? 0.0 : math.max(2.0, plotH * b.delivery / nice * progress);
      var hM = b.market <= 0 ? 0.0 : math.max(2.0, plotH * b.market / nice * progress);
      final gap = hD > 0 && hM > 0 ? 2.0 : 0.0;
      if (hD + gap + hM > plotH) {
        final k = (plotH - gap) / (hD + hM);
        hD *= k;
        hM *= k;
      }
      final x0 = cx - w / 2, x1 = cx + w / 2;
      if (hD > 0) {
        final rr = hM > 0 ? Radius.zero : Radius.circular(math.min(r, hD));
        canvas.drawRRect(
          RRect.fromLTRBAndCorners(x0, base - hD, x1, base, topLeft: rr, topRight: rr),
          dPaint,
        );
      }
      if (hM > 0) {
        final y1 = base - hD - gap;
        final rr = Radius.circular(math.min(r, hM));
        canvas.drawRRect(RRect.fromLTRBAndCorners(x0, y1 - hM, x1, y1, topLeft: rr, topRight: rr), mPaint);
      }
      if (i == labelled && b.total > 0 && progress > 0.6) {
        final tp = _text(moneyShort(b.total), bold: true, color: Pan.cacao);
        final x = (cx - tp.width / 2).clamp(left, size.width - tp.width);
        tp.paint(canvas, Offset(x, base - hD - gap - hM - tp.height - 3));
      }
      final label = labels.length > i ? labels[i] : null;
      if (label != null) {
        final isToday = today == i;
        final tp = _text(label, bold: isToday || selected == i, color: isToday ? Pan.cacao : Pan.canela);
        final x = (cx - tp.width / 2).clamp(0.0, size.width - tp.width);
        tp.paint(canvas, Offset(x, base + 5));
      }
    }
  }

  @override
  bool shouldRepaint(SalesBarsPainter old) =>
      old.buckets != buckets || old.selected != selected || old.progress != progress || old.today != today;
}

/// Una barrita acostada (para panes, días y horarios). Una sola serie: un solo color.
class _HBar extends StatelessWidget {
  final double fraction;
  final Color color;
  const _HBar({required this.fraction, this.color = SalesColors.domicilio});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
    duration: Motion.of(context, Motion.lento),
    curve: Motion.curva,
    builder: (context, f, _) => Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: math.max(f, 0.015),
        child: Container(
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
          ),
        ),
      ),
    ),
  );
}

/// Un renglón con su barrita: texto a la izquierda, número a la derecha.
class BarRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final String value;
  final String? valueNote;
  final double fraction;
  final Color color;
  const BarRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    required this.value,
    this.valueNote,
    required this.fraction,
    this.color = SalesColors.domicilio,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 30, child: leading),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(value, style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800)),
                        if (valueNote != null) Text(valueNote!, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                _HBar(fraction: fraction, color: color),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(subtitle!, style: theme.textTheme.bodySmall),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cobrado, por cobrar, efectivo y transferencia.
class _MoneyCard extends StatelessWidget {
  final SalesStats stats;
  const _MoneyCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final paidShare = s.total == 0 ? 1.0 : (s.collected / s.total).clamp(0.0, 1.0);
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle('Cobro', subtitle: s.unpaidCount == 0 ? 'Todo lo vendido ya está cobrado ✓' : null),
          if (s.unpaidCount > 0) ...[
            // Una sola barra partida en dos: lo cobrado y lo que falta.
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 8,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: math.max(1, (paidShare * 1000).round()),
                      child: const ColoredBox(color: SalesColors.sube),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      flex: math.max(1, ((1 - paidShare) * 1000).round()),
                      child: const ColoredBox(color: SalesColors.baja),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          _Line(emoji: '✅', label: 'Cobrado', value: money(s.collected)),
          if (s.unpaidCount > 0)
            _Line(
              emoji: '⚠️',
              label: 'Falta marcar como cobrado (${s.unpaidCount})',
              value: money(s.unpaid),
              color: Pan.terracota,
            ),
          const Divider(height: 18),
          _Line(emoji: '💵', label: 'Efectivo', value: money(s.cash)),
          _Line(emoji: '🏦', label: 'Transferencia', value: money(s.transfer)),
          // Dinero que ya tenías de antes (por ejemplo, una transferencia doble).
          if (s.credit > 0) _Line(emoji: '💰', label: 'Con saldo a favor', value: money(s.credit)),
          if (s.shipping > 0) _Line(emoji: '🛵', label: 'Envíos (ya incluidos)', value: money(s.shipping)),
          if (s.unpaidCount > 0 || s.unmarked > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => const HistoryPage())),
                  icon: const Icon(Icons.inventory_2_rounded),
                  label: const Text('Marcarlos en el Historial'),
                ),
              ),
            ),
          if (s.unmarked > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${_plural(s.unmarked, 'pedido', 'pedidos')} de días pasados sin marcar como entregado '
                '(no cuenta${s.unmarked == 1 ? '' : 'n'} aquí).',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// Qué pan sale más.
class _ProductsCard extends StatelessWidget {
  final SalesStats stats;
  const _ProductsCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final bread = s.products.where((p) => !p.extra).toList();
    final extras = s.products.where((p) => p.extra).toList();
    final breadTotal = bread.fold(0, (a, p) => a + p.pieces);
    final maxPieces = s.products.fold(0, (a, p) => math.max(a, p.pieces));
    final gifts = bread.fold(0, (a, p) => a + p.gifts);
    Widget row(ProductSales p) {
      final flavors = [
        ...(p.flavors.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).map(
          (e) => '${e.key} ${e.value}',
        ),
        if (p.gifts > 0) '🎁 ${p.gifts} de regalo',
      ].join(' · ');
      final unit = p.extra ? _plural(p.pieces, 'vendido', 'vendidos') : _plural(p.pieces, 'pieza', 'piezas');
      return BarRow(
        leading: Text(productArt(p.name).$1, style: const TextStyle(fontSize: 20)),
        title: p.name,
        value: unit,
        valueNote: p.extra || breadTotal == 0
            ? money(p.money)
            : '${_pct(p.pieces / breadTotal)} · ${money(p.money)}',
        subtitle: flavors.isEmpty ? null : flavors,
        fraction: maxPieces == 0 ? 0 : p.pieces / maxPieces,
      );
    }

    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle('Lo que más se vende'),
          for (final p in bread) row(p),
          if (extras.isNotEmpty) ...[
            const Divider(height: 18),
            Text(
              'Solo en el mercadito',
              style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w800),
            ),
            for (final p in extras) row(p),
          ],
          if (gifts > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Incluye ${_plural(gifts, 'pieza regalada', 'piezas regaladas')} '
                '(${_giftWhere(gifts, s.marketGifts)}).',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// De dónde salieron las piezas regaladas: el mercadito, la lealtad y la bienvenida.
String _giftWhere(int gifts, int market) {
  final promos = gifts - market;
  if (market <= 0) return 'lealtad y bienvenida';
  if (promos <= 0) return 'en el mercadito';
  return '$market en el mercadito y $promos de lealtad y bienvenida';
}

/// Qué días de la semana vendes más (promedio por día que vendiste).
class _WeekdaysCard extends StatelessWidget {
  final SalesStats stats;
  const _WeekdaysCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final days = stats.weekdays.where((w) => w.days > 0).toList();
    final top = stats.strongDays.first;
    final maxAvg = top.average;
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle('Tus días más fuertes', subtitle: 'Lo que vendes en promedio cada día que vendes'),
          for (final w in days)
            BarRow(
              leading: w == top ? const Text('⭐', style: TextStyle(fontSize: 18)) : const SizedBox(),
              title: capitalize(_weekdayNames[w.weekday - 1]),
              value: money(w.average),
              valueNote: '${w.averagePieces.round()} pzas · ${_plural(w.days, 'día', 'días')}',
              fraction: maxAvg == 0 ? 0 : w.average / maxAvg,
            ),
        ],
      ),
    );
  }
}

/// A qué hora piden más.
class _HoursCard extends StatelessWidget {
  final SalesStats stats;
  const _HoursCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final hours = stats.hours;
    final maxP = hours.fold(0, (a, h) => math.max(a, h.pieces));
    final topHour = hours.reduce((a, b) => b.pieces > a.pieces ? b : a);
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle('Horarios más pedidos', subtitle: 'Pedidos entregados, por hora'),
          for (final h in hours)
            BarRow(
              leading: Text(h == topHour ? '⭐' : '⏰', style: const TextStyle(fontSize: 18)),
              title: '${clockLabel(h.hour * 60)} a ${clockLabel((h.hour + 1) * 60)}',
              value: _plural(h.pieces, 'pieza', 'piezas'),
              valueNote: _plural(h.orders, 'pedido', 'pedidos'),
              fraction: maxP == 0 ? 0 : h.pieces / maxP,
            ),
        ],
      ),
    );
  }
}

/// Los que más te compran.
class _CustomersCard extends StatelessWidget {
  final SalesStats stats;
  const _CustomersCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final top = s.customers.take(5).toList();
    final nuevos = s.newCustomers;
    final volvieron = s.customers.length - nuevos;
    const medals = ['🥇', '🥈', '🥉'];
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            'Tus mejores clientes',
            subtitle:
                '${_plural(s.customers.length, 'cliente te compró', 'clientes te compraron')}'
                '${nuevos > 0 ? ' · ${_plural(nuevos, 'nuevo', 'nuevos')}' : ''}'
                '${nuevos > 0 && volvieron > 0 ? ' · $volvieron ya te conocían' : ''}',
          ),
          for (final (i, c) in top.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 30,
                    child: i < 3
                        ? Text(medals[i], style: const TextStyle(fontSize: 20))
                        : Text('${i + 1}', textAlign: TextAlign.center, style: theme.textTheme.titleSmall),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: c.name),
                              if (c.isNew)
                                const TextSpan(
                                  text: '  nuevo',
                                  style: TextStyle(
                                    color: Pan.salvia,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              if (c.noApp)
                                const TextSpan(
                                  text: '  sin app',
                                  style: TextStyle(
                                    color: Pan.canela,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          '${_plural(c.orders, 'pedido', 'pedidos')} · ${_plural(c.pieces, 'pieza', 'piezas')}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Text(
                    money(c.total),
                    style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Cómo le fue al mercadito en el periodo.
class _MarketCard extends StatelessWidget {
  final SalesStats stats;
  const _MarketCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final st = s.marketSellThrough;
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            'Mercadito',
            subtitle: s.markets > 1 ? '${s.markets} mercaditos' : null,
            trailing: Text(
              money(s.market),
              style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo),
            ),
          ),
          _Line(emoji: '🧺', label: 'Ventas', value: '${s.marketSales}'),
          if (s.marketGifts > 0)
            _Line(
              emoji: '🎁',
              label: 'Regalaste (valían ${money(s.marketGiftValue)})',
              value: _plural(s.marketGifts, 'pieza', 'piezas'),
            ),
          if (s.marketDiscounted > 0)
            _Line(
              emoji: '🏷️',
              label: '${_plural(s.marketDiscounted, 'pieza', 'piezas')} a otro precio',
              value: '${s.marketDiscount >= 0 ? '−' : '+'}${money(s.marketDiscount.abs())}',
            ),
          if (st != null) ...[
            const SizedBox(height: 8),
            Text(
              '${s.marketGifts > 0 ? 'Salieron' : 'Vendiste'} ${s.marketSold} de ${s.marketBrought} piezas '
              'que llevaste (${_pct(st)})',
              style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            _HBar(fraction: st, color: SalesColors.mercadito),
            if (s.marketLeft > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Sobr${s.marketLeft == 1 ? 'ó' : 'aron'} ${_plural(s.marketLeft, 'pieza', 'piezas')}.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Invitación a poner costos (cuando todavía no hay ninguno).
class ProfitInvite extends StatelessWidget {
  const ProfitInvite({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      color: Pan.salviaClara,
      onTap: () => openCosts(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('💰', style: TextStyle(fontSize: 26)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Saca tu ganancia real', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Pon lo que te cuesta hacer cada pan (harina, mantequilla, relleno, la bolsa…) '
                  'y aquí ves cuánto te queda de verdad, ya sin insumos ni gasolina.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Poner mis costos →',
                  style: TextStyle(fontWeight: FontWeight.w800, color: Pan.caramelo),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "▲ 12% más que la semana pasada" para la ganancia. Null si no hay con qué comparar.
({String arrow, String text, int sign})? profitChangeLabel(ProfitStats now, ProfitStats before) {
  final f = salesChange(now.profit, before.profit);
  if (f == null) return null;
  final vs = comparedTo(before.period);
  if (f.abs() < 0.005) return (arrow: '=', text: 'Igual que $vs', sign: 0);
  return f > 0
      ? (arrow: '▲', text: '${_pct(f)} más que $vs', sign: 1)
      : (arrow: '▼', text: '${_pct(-f)} menos que $vs', sign: -1);
}

/// "12 km", "8.5 km".
String _km(double km) =>
    km >= 10 || km == km.roundToDouble() ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';

/// Ganancia real: lo vendido menos insumos y gasolina, con una barra partida.
class ProfitCard extends StatelessWidget {
  final ProfitStats profit;
  final ProfitStats? before;
  const ProfitCard({super.key, required this.profit, this.before});

  @override
  Widget build(BuildContext context) {
    final p = profit;
    final theme = Theme.of(context);
    final change = before == null ? null : profitChangeLabel(p, before!);
    final margin = p.margin;
    final losing = p.profit < 0;
    final costedPieces = p.products.where((x) => x.known && !x.extra).fold(0, (a, x) => a + x.pieces);
    final costedExtras = p.products.where((x) => x.known && x.extra).fold(0, (a, x) => a + x.pieces);
    final showGas = p.gasOn && p.routes > 0 && p.gas > 0;
    final missing = p.missing.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardTitle(
            'Ganancia real',
            subtitle: 'Lo vendido menos lo que te cuesta hacerlo',
            trailing: TextButton(onPressed: () => openCosts(context), child: const Text('Costos')),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: p.profit),
            duration: Motion.of(context, const Duration(milliseconds: 700)),
            curve: Motion.curva,
            builder: (context, v, _) => Text(
              money(v),
              style: TextStyle(
                fontSize: 34,
                height: 1.15,
                fontWeight: FontWeight.w800,
                color: losing ? Pan.terracota : Pan.cacao,
              ),
            ),
          ),
          if (change != null)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${change.arrow} ',
                    style: TextStyle(
                      color: switch (change.sign) {
                        1 => SalesColors.sube,
                        -1 => SalesColors.baja,
                        _ => Pan.canela,
                      },
                    ),
                  ),
                  TextSpan(text: change.text),
                ],
              ),
              style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
            ),
          const SizedBox(height: 4),
          Text(
            losing
                ? 'Estás perdiendo: lo que gastas es más de lo que vendes. Revisa tus costos o tus precios.'
                : margin == null
                ? ''
                : 'Te quedas con \$${(margin * 100).round()} de cada \$100 que vendes.',
            style: theme.textTheme.bodyMedium!.copyWith(color: losing ? Pan.terracota : null),
          ),
          if (!losing && p.sales > 0) ...[
            const SizedBox(height: 12),
            Semantics(
              label:
                  'De ${money(p.sales)}: insumos ${money(p.ingredients)}'
                  '${showGas ? ', gasolina ${money(p.gas)}' : ''}, te quedó ${money(p.profit)}',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 10,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (amount, color) in [
                        (p.ingredients, SalesColors.insumos),
                        if (showGas) (p.gas, SalesColors.gasolina),
                        (p.profit, SalesColors.ganancia),
                      ])
                        if (amount > 0) ...[
                          Expanded(
                            flex: math.max(1, (amount / p.sales * 1000).round()),
                            child: ColoredBox(color: color),
                          ),
                          if (color != SalesColors.ganancia) const SizedBox(width: 2),
                        ],
                    ],
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          _Line(emoji: '🧾', label: 'Vendiste', value: money(p.sales)),
          _KeyLine(
            color: SalesColors.insumos,
            label:
                'Insumos (${_plural(costedPieces, 'pieza', 'piezas')}'
                '${costedExtras > 0 ? ' + $costedExtras del mercadito' : ''})',
            value: '−${money(p.ingredients)}',
          ),
          if (p.giftIngredients >= 1)
            Padding(
              padding: const EdgeInsets.only(left: 26, bottom: 2),
              child: Text(
                'Incluye ${money(p.giftIngredients)} de ${_plural(p.giftPieces, 'pieza regalada', 'piezas regaladas')}.',
                style: theme.textTheme.bodySmall,
              ),
            ),
          if (showGas)
            _KeyLine(
              color: SalesColors.gasolina,
              label: 'Gasolina aprox. (${_km(p.gasKm)}, ${_plural(p.routes, 'reparto', 'repartos')})',
              value: '−${money(p.gas)}',
            ),
          const Divider(height: 14),
          _KeyLine(
            color: losing ? Pan.terracota : SalesColors.ganancia,
            label: 'Te quedó',
            value: money(p.profit),
            bold: true,
          ),
          if (missing.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 4),
              decoration: BoxDecoration(
                color: const Color(0xFFF8E1DC),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '⚠️ Sin costo: ${missing.take(4).map((e) => '${e.key} (${e.value})').join(', ')}'
                    '${missing.length > 4 ? '…' : ''}. No se restaron, así que tu ganancia real es menor.',
                    style: theme.textTheme.bodySmall!.copyWith(
                      color: Pan.terracota,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextButton(onPressed: () => openCosts(context), child: const Text('Poner costos')),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Un renglón con un cuadrito de color (la leyenda de la barra) en lugar de emoji.
class _KeyLine extends StatelessWidget {
  final Color color;
  final String label;
  final String value;
  final bool bold;
  const _KeyLine({required this.color, required this.label, required this.value, this.bold = false});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
              ),
            ),
          ),
          Expanded(
            child: Text(label, style: bold ? style.copyWith(fontWeight: FontWeight.w800) : style),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: style.copyWith(fontWeight: FontWeight.w800, fontSize: bold ? 17 : null),
          ),
        ],
      ),
    );
  }
}

/// Lo que te deja cada pan: lo cobrado menos sus insumos.
class ProductProfitCard extends StatelessWidget {
  final ProfitStats profit;
  const ProductProfitCard({super.key, required this.profit});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final known = profit.products.where((p) => p.known).toList();
    final unknown = profit.products.where((p) => !p.known).toList();
    final maxProfit = known.fold(0.0, (a, p) => math.max(a, p.profit));
    return PanCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _CardTitle(
            'Lo que te deja cada pan',
            subtitle: 'Lo cobrado menos sus insumos (también los de las piezas regaladas)',
          ),
          for (final p in known)
            BarRow(
              leading: Text(productArt(p.name).$1, style: const TextStyle(fontSize: 20)),
              title: p.name,
              value: money(p.profit),
              valueNote: p.profitPerPiece == null
                  ? null
                  : '${moneyCents(p.profitPerPiece!)} ${p.extra ? 'c/u' : 'por pieza'}',
              subtitle: 'Cobraste ${money(p.money)} · insumos ${money(p.cost)}',
              fraction: maxProfit <= 0 ? 0 : math.max(0, p.profit) / maxProfit,
              color: SalesColors.ganancia,
            ),
          if (unknown.isNotEmpty) ...[
            const Divider(height: 18),
            Text(
              'Sin costo todavía: ${unknown.map((p) => p.name).join(', ')}.',
              style: theme.textTheme.bodySmall,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => openCosts(context), child: const Text('Poner costos')),
            ),
          ],
        ],
      ),
    );
  }
}

/// Tarjetita para el panel (arriba de Demanda): lo vendido esta semana y cómo
/// va contra la pasada. Al tocarla abre Ventas. Solo lee dos semanas de datos.
class SalesTeaser extends StatefulWidget {
  const SalesTeaser({super.key});

  @override
  State<SalesTeaser> createState() => _SalesTeaserState();
}

class _SalesTeaserState extends State<SalesTeaser> {
  late final DateTime _now = DateTime.now();
  late final SalesPeriod _week = SalesPeriod.containing(SalesRange.semana, _now);
  late final Stream<List<BakeryOrder>> _orders = Repo.instance
      .ordersBetween(_week.shift(-1).from, _week.to)
      .handleError((_) {});
  late final Stream<List<MarketSale>> _sales = Repo.instance
      .marketSalesBetween(_week.shift(-1).from, _week.to)
      .handleError((_) {});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<List<BakeryOrder>>(
      stream: _orders,
      builder: (context, oSnap) => StreamBuilder<List<MarketSale>>(
        stream: _sales,
        builder: (context, sSnap) {
          final orders = oSnap.data ?? const <BakeryOrder>[];
          final sales = sSnap.data ?? const <MarketSale>[];
          final ready = oSnap.hasData;
          final s = SalesStats.compute(period: _week, orders: orders, sales: sales, now: _now);
          final prev = SalesStats.compute(
            period: _week.previousToDate(_now),
            orders: orders,
            sales: sales,
            now: _now,
          );
          final change = ready ? changeLabel(s, prev) : null;
          return PanCard(
            margin: const EdgeInsets.only(top: 8, bottom: 6),
            gradient: const LinearGradient(
              colors: [Pan.mielClara, Pan.harina],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
            onTap: () => openSales(context),
            child: Row(
              children: [
                const Text('📈', style: TextStyle(fontSize: 26)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Ventas de esta semana', style: theme.textTheme.bodySmall),
                      Text(
                        ready ? money(s.total) : '…',
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Pan.cacao),
                      ),
                      Text(
                        change == null
                            ? 'Toca para ver tus números'
                            : '${change.arrow} ${change.text.replaceFirst(' a estas alturas', '')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Pan.canela),
              ],
            ),
          );
        },
      ),
    );
  }
}

Future<void> openSales(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SalesPage()));
