import '../models.dart';
import 'schedule.dart';

/// Ventas: los números del negocio para la pantalla "Ventas" del dueño.
///
/// Junta los pedidos (de la app, a domicilio o en un punto, y los que el dueño
/// anota a mano) con las ventas del mercadito (café incluido) y saca cuánto se
/// vendió en una semana, un mes o un año, comparado con el periodo anterior.
///
/// - Cuenta como vendido solo lo **entregado** (igual que el Historial) y las
///   ventas del mercadito que no se cancelaron.
/// - Lo que falta entregar de hoy en adelante va aparte, como "por entregar".
/// - Pedidos de días que ya pasaron y nunca se marcaron entregados no cuentan
///   (se avisan como "sin marcar entregado", para que no se pierdan).
/// - Cada pedido cuenta en la fecha en que se entrega (no en la que se pidió).

enum SalesRange { semana, mes, anio }

const salesRangeLabels = {SalesRange.semana: 'Semana', SalesRange.mes: 'Mes', SalesRange.anio: 'Año'};

/// Días entre dos fechas (sin que el cambio de horario mueva la cuenta).
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Lo que vende la caja del mercadito fuera del catálogo (el café): su id empieza con "extra-".
bool isMarketExtra(String productId) => productId.startsWith('extra-');

/// Un periodo para ver ventas: una semana (lunes a domingo), un mes o un año.
class SalesPeriod {
  final SalesRange range;

  /// Primer día (a medianoche).
  final DateTime start;

  /// Día siguiente al último (no entra).
  final DateTime end;

  const SalesPeriod(this.range, this.start, this.end);

  /// El periodo de [range] donde cae [day].
  factory SalesPeriod.containing(SalesRange range, DateTime day) {
    switch (range) {
      case SalesRange.semana:
        final s = DateTime(day.year, day.month, day.day - (day.weekday - DateTime.monday));
        return SalesPeriod(range, s, DateTime(s.year, s.month, s.day + 7));
      case SalesRange.mes:
        return SalesPeriod(range, DateTime(day.year, day.month), DateTime(day.year, day.month + 1));
      case SalesRange.anio:
        return SalesPeriod(range, DateTime(day.year), DateTime(day.year + 1));
    }
  }

  /// [n] periodos antes (negativo) o después.
  SalesPeriod shift(int n) => switch (range) {
    SalesRange.semana => SalesPeriod.containing(range, DateTime(start.year, start.month, start.day + 7 * n)),
    SalesRange.mes => SalesPeriod.containing(range, DateTime(start.year, start.month + n)),
    SalesRange.anio => SalesPeriod.containing(range, DateTime(start.year + n)),
  };

  String get from => dateKey(start);

  /// Primer día que ya no entra.
  String get to => dateKey(end);

  /// Último día que sí entra.
  DateTime get last => DateTime(end.year, end.month, end.day - 1);

  int get length => daysBetween(start, end);

  /// Si la fecha (o id de reparto, "2026-11-25-2") cae en el periodo.
  bool contains(String date) {
    final d = dayDateOf(date);
    return d.compareTo(from) >= 0 && d.compareTo(to) < 0;
  }

  /// El periodo de hoy (va a la mitad).
  bool isCurrent(DateTime now) => contains(dateKey(now));

  /// Todavía no empieza.
  bool isFuture(DateTime now) => from.compareTo(dateKey(now)) > 0;

  /// El periodo anterior para comparar. Si este va a la mitad, solo los mismos
  /// días del anterior ("a estas alturas"): el martes se compara lunes y martes
  /// contra lunes y martes de la semana pasada, no contra la semana completa.
  SalesPeriod previousToDate(DateTime now) {
    final prev = shift(-1);
    if (!isCurrent(now)) return prev;
    final n = daysBetween(start, now) + 1;
    final cut = DateTime(prev.start.year, prev.start.month, prev.start.day + n);
    return SalesPeriod(range, prev.start, cut.isBefore(prev.end) ? cut : prev.end);
  }

  /// Si es el anterior recortado (para decir "a estas alturas").
  bool get isPartial => SalesPeriod.containing(range, start).end != end;

  @override
  bool operator ==(Object other) =>
      other is SalesPeriod && other.range == range && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(range, start, end);
}

/// Una barrita de la gráfica: un día (semana o mes) o un mes (año).
class SalesBucket {
  final DateTime start;
  final double delivery;
  final double market;
  final int pieces;
  final int orders;
  final int marketSales;
  const SalesBucket({
    required this.start,
    this.delivery = 0,
    this.market = 0,
    this.pieces = 0,
    this.orders = 0,
    this.marketSales = 0,
  });

  double get total => delivery + market;
}

/// Un pan (o el café) y cuánto salió de él.
class ProductSales {
  final String name;

  /// Todas las piezas que salieron (con las regaladas).
  final int pieces;
  final int gifts;

  /// Dinero de las piezas cobradas (sin envío).
  final double money;

  /// Cuántas de cada sabor (solo panes con sabores).
  final Map<String, int> flavors;

  /// Se vende solo en el mercadito (el café): no es pan.
  final bool extra;

  const ProductSales({
    required this.name,
    required this.pieces,
    this.gifts = 0,
    this.money = 0,
    this.flavors = const {},
    this.extra = false,
  });
}

/// Un día de la semana: cuánto vendes en promedio cuando vendes ese día.
class WeekdaySales {
  /// 1 = lunes … 7 = domingo.
  final int weekday;
  final double total;
  final int pieces;

  /// Cuántos de esos días hubo ventas.
  final int days;
  const WeekdaySales({required this.weekday, this.total = 0, this.pieces = 0, this.days = 0});

  double get average => days == 0 ? 0 : total / days;
  double get averagePieces => days == 0 ? 0 : pieces / days;
}

/// Pedidos que empiezan en esa hora (8 = de 8:00 a 9:00).
class HourSales {
  final int hour;
  final int pieces;
  final int orders;
  const HourSales({required this.hour, this.pieces = 0, this.orders = 0});
}

/// Un cliente y lo que te compró en el periodo.
class CustomerSales {
  final String key;
  final String name;
  final double total;
  final int orders;
  final int pieces;

  /// Pedido anotado a mano (no tiene la app).
  final bool noApp;

  /// Su primer pedido entregado fue en este periodo.
  final bool isNew;
  const CustomerSales({
    required this.key,
    required this.name,
    this.total = 0,
    this.orders = 0,
    this.pieces = 0,
    this.noApp = false,
    this.isNew = false,
  });
}

/// Con qué se reconoce a un cliente: su cuenta, o su nombre si se anotó a mano sin cuenta.
String customerKeyOf(BakeryOrder o) =>
    o.customerId.isNotEmpty ? o.customerId : 'sin-app:${o.customerName.trim().toLowerCase()}';

/// Todos los números de un periodo.
class SalesStats {
  final SalesPeriod period;

  /// Pedidos entregados (con envío).
  final double delivery;

  /// Ventas del mercadito (sin canceladas).
  final double market;
  final int orders;
  final int marketSales;

  /// Piezas de pan que salieron (con las regaladas; sin el café).
  final int pieces;
  final int giftPieces;
  final double shipping;
  final double cash;
  final double transfer;

  /// Pagado con saldo a favor (dinero que el cliente ya había dado antes).
  final double credit;

  /// Entregado sin marcar como cobrado (efectivo) o verificado (transferencia).
  final double unpaid;
  final int unpaidCount;

  /// Pedidos de hoy en adelante que todavía no se entregan.
  final double upcoming;
  final int upcomingCount;
  final int upcomingPieces;

  /// Pedidos de días que ya pasaron que nunca se marcaron entregados.
  final int unmarked;

  /// Días distintos con algo vendido.
  final int saleDays;

  final List<SalesBucket> buckets;

  /// Del que más piezas salieron al que menos.
  final List<ProductSales> products;

  /// Lunes a domingo (siempre 7).
  final List<WeekdaySales> weekdays;

  /// Por hora de entrega, en orden.
  final List<HourSales> hours;

  /// Clientes que recibieron pedido, del que más compró al que menos.
  final List<CustomerSales> customers;

  /// Piezas de pan que llevaste a los mercaditos del periodo, y cuántas de esas
  /// salieron (vendidas o regaladas).
  final int marketBrought;
  final int marketSold;

  /// Piezas de pan regaladas en el mercadito, y lo que valían a precio normal.
  final int marketGifts;
  final double marketGiftValue;

  /// Piezas del mercadito vendidas a otro precio, y cuánto menos se cobró
  /// (negativo si se cobró más).
  final int marketDiscounted;
  final double marketDiscount;
  final int markets;

  const SalesStats({
    required this.period,
    this.delivery = 0,
    this.market = 0,
    this.orders = 0,
    this.marketSales = 0,
    this.pieces = 0,
    this.giftPieces = 0,
    this.shipping = 0,
    this.cash = 0,
    this.transfer = 0,
    this.credit = 0,
    this.unpaid = 0,
    this.unpaidCount = 0,
    this.upcoming = 0,
    this.upcomingCount = 0,
    this.upcomingPieces = 0,
    this.unmarked = 0,
    this.saleDays = 0,
    this.buckets = const [],
    this.products = const [],
    this.weekdays = const [],
    this.hours = const [],
    this.customers = const [],
    this.marketBrought = 0,
    this.marketSold = 0,
    this.marketGifts = 0,
    this.marketGiftValue = 0,
    this.marketDiscounted = 0,
    this.marketDiscount = 0,
    this.markets = 0,
  });

  /// Todo lo vendido: a domicilio (y puntos de entrega) + mercadito.
  double get total => delivery + market;

  /// Lo que ya tienes en la mano: lo vendido menos lo que falta cobrar.
  double get collected => total - unpaid;

  bool get isEmpty => total == 0 && orders == 0 && marketSales == 0;

  /// Lo que gasta un cliente en un pedido, en promedio (con envío).
  double get averageOrder => orders == 0 ? 0 : delivery / orders;

  double get averagePiecesPerOrder => orders == 0 ? 0 : customers.fold(0, (s, c) => s + c.pieces) / orders;

  /// Lo que vendes en un día que sí vendes.
  double get averagePerDay => saleDays == 0 ? 0 : total / saleDays;

  int get newCustomers => customers.where((c) => c.isNew).length;

  /// Del mercadito: qué parte de lo que llevaste se vendió (0 a 1). Null si no llevaste.
  double? get marketSellThrough => marketBrought == 0 ? null : (marketSold / marketBrought).clamp(0, 1);

  int get marketLeft => (marketBrought - marketSold).clamp(0, 1 << 30);

  /// La barrita con más venta (null si no hubo ventas).
  SalesBucket? get bestBucket {
    SalesBucket? best;
    for (final b in buckets) {
      if (b.total > 0 && (best == null || b.total > best.total)) best = b;
    }
    return best;
  }

  /// Días de la semana con ventas, del de más venta promedio al de menos.
  List<WeekdaySales> get strongDays =>
      weekdays.where((w) => w.days > 0).toList()..sort((a, b) => b.average.compareTo(a.average));

  /// Saca los números de [period].
  ///
  /// [orders] pueden ser todos los pedidos (de cualquier fecha): los de otras
  /// fechas sirven para saber qué clientes son nuevos. [sales] y [markets] son
  /// las ventas y los mercaditos (se filtran por fecha aquí).
  factory SalesStats.compute({
    required SalesPeriod period,
    required Iterable<BakeryOrder> orders,
    Iterable<MarketSale> sales = const [],
    Iterable<Market> markets = const [],
    required DateTime now,
  }) {
    final today = dateKey(now);
    final yearly = period.range == SalesRange.anio;
    final nBuckets = yearly ? 12 : period.length;
    final bDelivery = List<double>.filled(nBuckets, 0);
    final bMarket = List<double>.filled(nBuckets, 0);
    final bPieces = List<int>.filled(nBuckets, 0);
    final bOrders = List<int>.filled(nBuckets, 0);
    final bSales = List<int>.filled(nBuckets, 0);
    int? bucketOf(String date) {
      final d = parseDateKey(date);
      final i = yearly ? (d.year - period.start.year) * 12 + d.month - 1 : daysBetween(period.start, d);
      return i >= 0 && i < nBuckets ? i : null;
    }

    // Por fecha (para los días de la semana): dinero y piezas.
    final dayTotal = <String, double>{};
    final dayPieces = <String, int>{};

    // Por pan.
    final pPieces = <String, int>{};
    final pGifts = <String, int>{};
    final pMoney = <String, double>{};
    final pFlavors = <String, Map<String, int>>{};
    final pExtra = <String, bool>{};
    void addItem(OrderItem it) {
      final name = it.name.trim().isEmpty ? 'Pan' : it.name.trim();
      pPieces.update(name, (v) => v + it.qty, ifAbsent: () => it.qty);
      if (it.isGift) {
        pGifts.update(name, (v) => v + it.qty, ifAbsent: () => it.qty);
      } else {
        pMoney.update(name, (v) => v + it.total, ifAbsent: () => it.total);
      }
      final f = it.flavors;
      if (f != null && f.isNotEmpty) {
        final m = pFlavors.putIfAbsent(name, () => {});
        f.forEach((k, n) => m.update(k, (v) => v + n, ifAbsent: () => n));
      }
      pExtra[name] = isMarketExtra(it.productId);
    }

    int breadPieces(Iterable<OrderItem> items) =>
        items.where((i) => !isMarketExtra(i.productId)).fold(0, (s, i) => s + i.qty);

    // Primer pedido entregado de cada cliente (de todos los tiempos).
    final firstOrder = <String, String>{};
    for (final o in orders) {
      if (o.status != OrderStatus.entregado) continue;
      final k = customerKeyOf(o);
      final d = dayDateOf(o.deliveryDate);
      final prev = firstOrder[k];
      if (prev == null || d.compareTo(prev) < 0) firstOrder[k] = d;
    }

    double delivery = 0, shipping = 0, cash = 0, transfer = 0, credit = 0, unpaid = 0, upcoming = 0;
    var nOrders = 0,
        pieces = 0,
        gifts = 0,
        unpaidCount = 0,
        upcomingCount = 0,
        upcomingPieces = 0,
        unmarked = 0;
    final hourPieces = <int, int>{};
    final hourOrders = <int, int>{};
    final cTotal = <String, double>{};
    final cOrders = <String, int>{};
    final cPieces = <String, int>{};
    final cName = <String, String>{};

    for (final o in orders) {
      if (!period.contains(o.deliveryDate) || o.status == OrderStatus.cancelado) continue;
      final date = dayDateOf(o.deliveryDate);
      if (o.status != OrderStatus.entregado) {
        if (date.compareTo(today) >= 0) {
          upcoming += o.total;
          upcomingCount++;
          upcomingPieces += o.pieces;
        } else {
          unmarked++;
        }
        continue;
      }
      nOrders++;
      delivery += o.total;
      shipping += o.shippingFee;
      final p = breadPieces(o.items);
      pieces += p;
      gifts += o.giftCount();
      credit += o.creditUsed;
      final isCash = o.paymentMethod == PaymentMethod.efectivo;
      if (isCash) {
        cash += o.toPay;
      } else {
        transfer += o.toPay;
      }
      if (o.toPay > 0 && !(isCash ? o.cashCollected : o.paymentVerified)) {
        unpaid += o.toPay;
        unpaidCount++;
      }
      final b = bucketOf(date);
      if (b != null) {
        bDelivery[b] += o.total;
        bPieces[b] += p;
        bOrders[b]++;
      }
      dayTotal.update(date, (v) => v + o.total, ifAbsent: () => o.total);
      dayPieces.update(date, (v) => v + p, ifAbsent: () => p);
      for (final it in o.items) {
        addItem(it);
      }
      final h = _slotHour(o.slot);
      if (h != null) {
        hourPieces.update(h, (v) => v + p, ifAbsent: () => p);
        hourOrders.update(h, (v) => v + 1, ifAbsent: () => 1);
      }
      final k = customerKeyOf(o);
      cTotal.update(k, (v) => v + o.total, ifAbsent: () => o.total);
      cOrders.update(k, (v) => v + 1, ifAbsent: () => 1);
      cPieces.update(k, (v) => v + o.pieces, ifAbsent: () => o.pieces);
      cName[k] = o.customerName.trim().isEmpty ? 'Sin nombre' : o.customerName.trim();
    }

    // Mercadito.
    double market = 0, mGiftValue = 0, mDiscount = 0;
    var nSales = 0, mGifts = 0, mDiscounted = 0;
    final soldByMarket = <String, int>{};
    for (final s in sales) {
      if (s.cancelled || !period.contains(s.date)) continue;
      nSales++;
      market += s.total;
      final p = breadPieces(s.items);
      pieces += p;
      soldByMarket.update(s.marketId, (v) => v + p, ifAbsent: () => p);
      if (s.pay == MarketPay.efectivo) {
        cash += s.total;
      } else {
        transfer += s.total;
      }
      final b = bucketOf(s.date);
      if (b != null) {
        bMarket[b] += s.total;
        bPieces[b] += p;
        bSales[b]++;
      }
      final date = dayDateOf(s.date);
      dayTotal.update(date, (v) => v + s.total, ifAbsent: () => s.total);
      dayPieces.update(date, (v) => v + p, ifAbsent: () => p);
      for (final it in s.items) {
        addItem(it);
        if (isMarketExtra(it.productId)) continue;
        if (it.isGift) {
          mGifts += it.qty;
          mGiftValue += it.listTotal;
        } else if (it.specialPrice) {
          mDiscounted += it.qty;
          mDiscount += it.listTotal - it.total;
        }
      }
    }
    var brought = 0, broughtSold = 0, nMarkets = 0;
    for (final m in markets) {
      if (!period.contains(m.date)) continue;
      final b = m.items.where((i) => !isMarketExtra(i.productId)).fold(0, (s, i) => s + i.qty);
      if (b == 0) continue;
      nMarkets++;
      brought += b;
      broughtSold += (soldByMarket[m.id] ?? 0).clamp(0, b);
    }

    final saleDays = dayTotal.entries
        .where((e) => e.value > 0 || (dayPieces[e.key] ?? 0) > 0)
        .map((e) => e.key);
    final wTotal = List<double>.filled(7, 0);
    final wPieces = List<int>.filled(7, 0);
    final wDays = List<int>.filled(7, 0);
    for (final d in saleDays) {
      final i = parseDateKey(d).weekday - 1;
      wTotal[i] += dayTotal[d] ?? 0;
      wPieces[i] += dayPieces[d] ?? 0;
      wDays[i]++;
    }

    final products =
        [
          for (final name in pPieces.keys)
            ProductSales(
              name: name,
              pieces: pPieces[name]!,
              gifts: pGifts[name] ?? 0,
              money: pMoney[name] ?? 0,
              flavors: pFlavors[name] ?? const {},
              extra: pExtra[name] ?? false,
            ),
        ]..sort((a, b) {
          // El pan primero; el café (y lo demás del mercadito) al final.
          if (a.extra != b.extra) return a.extra ? 1 : -1;
          final c = b.pieces.compareTo(a.pieces);
          return c != 0 ? c : b.money.compareTo(a.money);
        });

    final customers =
        [
          for (final k in cTotal.keys)
            CustomerSales(
              key: k,
              name: cName[k]!,
              total: cTotal[k]!,
              orders: cOrders[k]!,
              pieces: cPieces[k]!,
              noApp: k.startsWith('sin-app:'),
              isNew: period.contains(firstOrder[k] ?? ''),
            ),
        ]..sort((a, b) {
          final c = b.total.compareTo(a.total);
          return c != 0 ? c : b.orders.compareTo(a.orders);
        });

    return SalesStats(
      period: period,
      delivery: delivery,
      market: market,
      orders: nOrders,
      marketSales: nSales,
      pieces: pieces,
      giftPieces: gifts + mGifts,
      shipping: shipping,
      cash: cash,
      transfer: transfer,
      credit: credit,
      unpaid: unpaid,
      unpaidCount: unpaidCount,
      upcoming: upcoming,
      upcomingCount: upcomingCount,
      upcomingPieces: upcomingPieces,
      unmarked: unmarked,
      saleDays: saleDays.length,
      buckets: [
        for (var i = 0; i < nBuckets; i++)
          SalesBucket(
            start: yearly
                ? DateTime(period.start.year, period.start.month + i)
                : DateTime(period.start.year, period.start.month, period.start.day + i),
            delivery: bDelivery[i],
            market: bMarket[i],
            pieces: bPieces[i],
            orders: bOrders[i],
            marketSales: bSales[i],
          ),
      ],
      products: products,
      weekdays: [
        for (var i = 0; i < 7; i++)
          WeekdaySales(weekday: i + 1, total: wTotal[i], pieces: wPieces[i], days: wDays[i]),
      ],
      hours: [
        for (final h in hourPieces.keys.toList()..sort())
          HourSales(hour: h, pieces: hourPieces[h]!, orders: hourOrders[h]!),
      ],
      customers: customers,
      marketBrought: brought,
      marketSold: broughtSold,
      marketGifts: mGifts,
      marketGiftValue: mGiftValue,
      marketDiscounted: mDiscounted,
      marketDiscount: mDiscount,
      markets: nMarkets,
    );
  }
}

int? _slotHour(String slot) {
  final h = int.tryParse(slot.split(':').first.trim());
  return h != null && h >= 0 && h < 24 ? h : null;
}

/// Cuánto cambió [now] contra [before], en porcentaje (0.23 = 23 % más).
/// Null si antes no hubo nada con qué comparar.
double? salesChange(double now, double before) => before <= 0 ? null : (now - before) / before;
