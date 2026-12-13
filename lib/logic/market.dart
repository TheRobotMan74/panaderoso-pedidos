import 'package:flutter/foundation.dart';

import '../models.dart';
import 'flavors.dart';

/// Mercadito: el dueño lleva panes a un puesto y la tablet hace de caja.
///
/// - El dueño abre el mercadito con cuántas piezas lleva de cada pan (y de
///   cada sabor). Eso se guarda en markets/{id}.
/// - Cada venta se guarda en marketSales/{id}, directo desde la tablet (sin
///   servidor), así funciona aunque la señal sea mala: Firestore la guarda en la
///   tablet y la sube sola cuando vuelve.
/// - Lo que queda = lo que llevas − lo vendido (sin las ventas canceladas).

/// Lo que se vende solo en el mercadito si el dueño nunca ha tocado la lista:
/// el café (vaso de 12 oz a $25).
const defaultMarketExtras = [MarketExtra(id: 'extra-cafe', name: 'Café', price: 25)];

/// La lista de config/mercadito. Sin documento (o sin la lista) trae el café;
/// si el dueño la dejó vacía, se respeta vacía.
List<MarketExtra> marketExtrasFrom(Map<String, dynamic>? data) {
  final raw = data?['extras'];
  if (raw is! List) return defaultMarketExtras;
  return [for (final x in raw) ?MarketExtra.fromMap(x)];
}

/// Precios fijos del mercadito (config/mercadito, campo "precios"): id del pan
/// → precio. Van aparte de los precios a domicilio del catálogo: el dueño los
/// pone una vez y cada mercadito que abre sale con ellos. Un pan sin precio
/// fijo sale con el de domicilio.
Map<String, double> marketPricesFrom(Map<String, dynamic>? data) {
  final raw = data?['precios'];
  if (raw is! Map) return const {};
  return {
    for (final MapEntry(:key, :value) in raw.entries)
      if (key is String && key.isNotEmpty && value is num && value >= 0) key: value.toDouble(),
  };
}

/// Con qué precio sale un pan al abrir un mercadito: el fijo, o el de domicilio.
double marketStartPrice(Product p, Map<String, double> fixed) => fixed[p.id] ?? p.price;

/// "Igual que la vez pasada" copia las piezas de [last]. El precio fijo gana
/// sobre el de esa vez (que pudo ser solo para ese día): el del pan con precio
/// fijo del mercadito, o el guardado de lo que solo se vende ahí (el café). Sin
/// precio fijo, se queda el de la vez pasada.
double sameAsLastPrice(MarketItem last, Map<String, double> fixed, List<MarketExtra> extras) =>
    fixed[last.productId] ??
    extras.where((x) => x.id == last.productId).firstOrNull?.price ??
    last.price;

/// Id para algo nuevo del mercadito (no choca con los ids del catálogo).
String newMarketExtraId(DateTime now) => 'extra-${now.millisecondsSinceEpoch}';

/// Un botón de la caja: un pan, o un sabor de un pan (cada sabor de dona es su
/// propio botón, para vender con un solo toque).
class MarketUnit {
  final MarketItem item;

  /// '' = pan sin sabores.
  final String flavor;
  const MarketUnit(this.item, this.flavor);

  String get key => unitKey(item.productId, flavor);

  /// Cuántas piezas llevas de este botón.
  int get brought => flavor.isEmpty ? item.qty : (item.flavors?[flavor] ?? 0);

  double get price => item.price;

  /// "Chocolatín" o "Donas · Chocolate".
  String get label => flavor.isEmpty ? item.name : '${item.name} · $flavor';
}

String unitKey(String productId, String flavor) => '$productId|$flavor';

/// Los botones de la caja, en el orden del mercadito. Los sabores que no
/// llevas (0 piezas) no salen.
List<MarketUnit> marketUnits(Market m) {
  final out = <MarketUnit>[];
  for (final it in m.items) {
    if (it.hasFlavors) {
      for (final f in sortFlavors(it.flavors!.keys)) {
        if ((it.flavors![f] ?? 0) > 0) out.add(MarketUnit(it, f));
      }
    } else if (it.qty > 0) {
      out.add(MarketUnit(it, ''));
    }
  }
  return out;
}

/// Piezas vendidas por botón (sin contar las ventas canceladas).
Map<String, int> soldByUnit(Iterable<MarketSale> sales) {
  final out = <String, int>{};
  void add(String key, int n) => out.update(key, (v) => v + n, ifAbsent: () => n);
  for (final s in sales) {
    if (s.cancelled) continue;
    for (final it in s.items) {
      final f = it.flavors;
      if (f != null && f.isNotEmpty) {
        f.forEach((flavor, n) => add(unitKey(it.productId, flavor), n));
      } else {
        add(unitKey(it.productId, ''), it.qty);
      }
    }
  }
  return out;
}

/// Lo que queda de cada botón (nunca menos de 0).
Map<String, int> remainingByUnit(List<MarketUnit> units, Iterable<MarketSale> sales) {
  final sold = soldByUnit(sales);
  return {for (final u in units) u.key: (u.brought - (sold[u.key] ?? 0)).clamp(0, 1 << 30)};
}

/// Los botones con lo que todavía queda arriba y los agotados hasta el fondo.
/// Cada grupo se queda en el orden del mercadito, así nada brinca de lugar
/// más que lo que se acaba (o lo que vuelve a haber).
List<MarketUnit> soldOutLast(List<MarketUnit> units, Map<String, int> remaining) {
  bool out(MarketUnit u) => (remaining[u.key] ?? 0) <= 0;
  return [
    for (final u in units)
      if (!out(u)) u,
    for (final u in units)
      if (out(u)) u,
  ];
}

/// Marca de las piezas regaladas en el mercadito (campo "regalo" del renglón).
const marketGift = 'mercadito';

/// Un renglón de la cuenta: un botón, cuántas piezas, cuántas de esas van de
/// regalo y a qué precio se cobran las demás.
class TicketLine {
  final MarketUnit unit;
  final int qty;

  /// De [qty], cuántas se regalan.
  final int gifts;

  /// Precio por pieza de las que sí se cobran (el normal o el que se puso).
  final double price;

  const TicketLine(this.unit, this.qty, {this.gifts = 0, required this.price});

  int get paid => qty - gifts;

  double get total => price * paid;

  /// Lo que valían a precio normal.
  double get listTotal => unit.price * qty;

  bool get specialPrice => price != unit.price && paid > 0;

  /// Algo se regala o se cobra a otro precio.
  bool get special => gifts > 0 || specialPrice;
}

/// Precios rápidos para cobrar una pieza más barata: el normal y $5 y $10 menos
/// (30 → 30, 25, 20). El dueño puede poner cualquier otro.
List<double> quickPrices(double normal) => [
      for (final p in [normal, normal - 5, normal - 10])
        if (p > 0) p,
    ];

/// La cuenta que se está armando en la caja. Recuerda el orden en que se
/// tocaron los panes, para que la lista se lea como se fue pidiendo.
///
/// Cada botón puede llevar piezas de regalo y un precio especial (para darse a
/// conocer en el mercadito): siguen saliendo de lo que llevas, pero no se
/// cobran (o se cobran a ese precio).
class MarketTicket extends ChangeNotifier {
  final Map<String, int> _qty = {};
  final Map<String, int> _gift = {};
  final Map<String, double> _price = {};

  int qtyOf(String key) => _qty[key] ?? 0;

  /// Cuántas piezas de ese botón van de regalo.
  int giftsOf(String key) => (_gift[key] ?? 0).clamp(0, qtyOf(key));

  /// Precio especial por pieza de ese botón (null = el normal).
  double? priceOf(String key) => _price[key];

  bool get isEmpty => _qty.isEmpty;

  /// Botones que hay en la cuenta.
  Iterable<String> get keys => _qty.keys;

  int get pieces => _qty.values.fold(0, (a, b) => a + b);

  /// Piezas de regalo en toda la cuenta.
  int get gifts => _qty.keys.fold(0, (s, k) => s + giftsOf(k));

  /// Hay algo regalado o con otro precio.
  bool get hasSpecial => gifts > 0 || _price.isNotEmpty;

  /// Agrega una pieza si todavía hay ([left] = lo que queda de ese botón).
  /// Regresa false si ya no alcanza.
  bool add(String key, {required int left}) {
    if (qtyOf(key) >= left) return false;
    _qty[key] = qtyOf(key) + 1;
    notifyListeners();
    return true;
  }

  void remove(String key) {
    final n = qtyOf(key) - 1;
    if (n <= 0) {
      _drop(key);
    } else {
      _qty[key] = n;
      _fitGift(key);
    }
    notifyListeners();
  }

  void _drop(String key) {
    _qty.remove(key);
    _gift.remove(key);
    _price.remove(key);
  }

  /// Si quitan piezas, las de regalo nunca son más que las que hay.
  void _fitGift(String key) {
    final g = _gift[key];
    if (g != null && g > qtyOf(key)) _gift[key] = qtyOf(key);
  }

  /// Cuántas piezas de ese botón se regalan (de 0 a las que hay en la cuenta).
  void setGifts(String key, int n) {
    final v = n.clamp(0, qtyOf(key));
    if (v == giftsOf(key)) return;
    if (v == 0) {
      _gift.remove(key);
    } else {
      _gift[key] = v;
    }
    notifyListeners();
  }

  /// Precio por pieza de ese botón. Null (o el mismo que el normal) = el normal.
  void setPrice(String key, double? price, {required double normal}) {
    final before = _price[key];
    if (price == null || price == normal || price < 0) {
      _price.remove(key);
    } else {
      _price[key] = price;
    }
    if (before != _price[key]) notifyListeners();
  }

  /// Todo vuelve al precio normal, sin regalos.
  void resetSpecial() {
    if (!hasSpecial) return;
    _gift.clear();
    _price.clear();
    notifyListeners();
  }

  void clear() {
    if (_qty.isEmpty && !hasSpecial) return;
    _qty.clear();
    _gift.clear();
    _price.clear();
    notifyListeners();
  }

  /// Si el dueño cambió lo que lleva (o alguien más vendió), que la cuenta
  /// no pida más de lo que queda. Regresa true si se tuvo que quitar algo.
  bool fitTo(Map<String, int> left) {
    var changed = false;
    for (final k in _qty.keys.toList()) {
      final max = left[k] ?? 0;
      if (_qty[k]! > max) {
        changed = true;
        if (max <= 0) {
          _drop(k);
        } else {
          _qty[k] = max;
          _fitGift(k);
        }
      }
    }
    if (changed) notifyListeners();
    return changed;
  }

  /// Renglones de la cuenta (botón y piezas), en el orden en que se pidieron.
  List<(MarketUnit, int)> lines(List<MarketUnit> units) => [
        for (final l in ticketLines(units)) (l.unit, l.qty),
      ];

  /// Renglones con sus regalos y su precio, en el orden en que se pidieron.
  /// Con [allGift] todo va de regalo (se escogió "Regalo" al cobrar).
  List<TicketLine> ticketLines(List<MarketUnit> units, {bool allGift = false}) {
    final byKey = {for (final u in units) u.key: u};
    return [
      for (final e in _qty.entries)
        if (byKey[e.key] case final u?)
          TicketLine(
            u,
            e.value,
            gifts: allGift ? e.value : giftsOf(e.key),
            price: _price[e.key] ?? u.price,
          ),
    ];
  }

  double total(List<MarketUnit> units, {bool allGift = false}) =>
      ticketLines(units, allGift: allGift).fold(0.0, (s, l) => s + l.total);

  /// Lo que valdría la cuenta a precio normal.
  double listTotal(List<MarketUnit> units) => ticketLines(units).fold(0.0, (s, l) => s + l.listTotal);

  /// La venta como renglones de pedido: un renglón por pan, con sus sabores juntos
  /// ("3 Donas: 2 Chocolate, 1 Caramelo"), igual que en los pedidos a domicilio.
  /// Lo regalado y lo que lleva otro precio van en su propio renglón, con su
  /// precio normal en `listPrice` (para Ventas y Ganancia).
  List<OrderItem> toItems(List<MarketUnit> units, {bool allGift = false}) {
    final order = <String>[];
    final qty = <String, int>{};
    final flavors = <String, Map<String, int>>{};
    final itemOf = <String, MarketItem>{};
    final priceOf = <String, double>{};
    final giftOf = <String, bool>{};
    void put(MarketUnit u, int n, {required double price, required bool gift}) {
      if (n <= 0) return;
      final id = u.item.productId;
      final k = '$id|${gift ? 'regalo' : price}';
      if (!itemOf.containsKey(k)) order.add(k);
      itemOf[k] = u.item;
      priceOf[k] = gift ? 0 : price;
      giftOf[k] = gift;
      qty.update(k, (v) => v + n, ifAbsent: () => n);
      if (u.flavor.isNotEmpty) {
        (flavors[k] ??= {}).update(u.flavor, (v) => v + n, ifAbsent: () => n);
      }
    }

    for (final l in ticketLines(units, allGift: allGift)) {
      put(l.unit, l.paid, price: l.price, gift: false);
      put(l.unit, l.gifts, price: 0, gift: true);
    }
    return [
      for (final k in order)
        OrderItem(
          productId: itemOf[k]!.productId,
          name: itemOf[k]!.name,
          price: priceOf[k]!,
          qty: qty[k]!,
          flavors: flavors[k],
          gift: giftOf[k]! ? marketGift : null,
          listPrice: giftOf[k]! || priceOf[k] != itemOf[k]!.price ? itemOf[k]!.price : null,
        ),
    ];
  }
}

/// Totales de un mercadito (o de varios, en el Historial).
class MarketSummary {
  /// Ventas hechas (sin las canceladas), también las que fueron solo regalo.
  final int sales;

  /// Todas las piezas que salieron (vendidas y regaladas).
  final int pieces;

  /// Piezas que llevaste (solo si se le pasan los mercaditos).
  final int brought;
  final double total;
  final double cash;
  final double transfer;

  /// Ventas que siguen en la tablet esperando señal para subirse.
  final int pending;

  /// Piezas regaladas, y lo que valían a precio normal.
  final int gifts;
  final double giftValue;

  /// Piezas vendidas a otro precio, y cuánto menos se cobró por ellas.
  final int discounted;
  final double discount;

  const MarketSummary({
    this.sales = 0,
    this.pieces = 0,
    this.brought = 0,
    this.total = 0,
    this.cash = 0,
    this.transfer = 0,
    this.pending = 0,
    this.gifts = 0,
    this.giftValue = 0,
    this.discounted = 0,
    this.discount = 0,
  });

  int get left => (brought - pieces).clamp(0, 1 << 30);

  /// Piezas que sí se cobraron.
  int get sold => pieces - gifts;

  factory MarketSummary.of(Iterable<MarketSale> sales, {Iterable<Market> markets = const []}) {
    var n = 0, pieces = 0, pending = 0, gifts = 0, discounted = 0;
    double total = 0, cash = 0, transfer = 0, giftValue = 0, discount = 0;
    for (final s in sales) {
      if (s.pending) pending++;
      if (s.cancelled) continue;
      n++;
      pieces += s.pieces;
      total += s.total;
      if (s.pay == MarketPay.efectivo) {
        cash += s.total;
      } else {
        transfer += s.total;
      }
      for (final it in s.items) {
        if (it.isGift) {
          gifts += it.qty;
          giftValue += it.listTotal;
        } else if (it.specialPrice) {
          discounted += it.qty;
          discount += it.listTotal - it.total;
        }
      }
    }
    return MarketSummary(
      sales: n,
      pieces: pieces,
      brought: markets.fold(0, (s, m) => s + m.pieces),
      total: total,
      cash: cash,
      transfer: transfer,
      pending: pending,
      gifts: gifts,
      giftValue: giftValue,
      discounted: discounted,
      discount: discount,
    );
  }
}

/// Un mercadito ya va al Historial cuando lo cerraste o cuando su día ya pasó.
bool marketFinished(Market m, {required String today}) => !m.open || m.date.compareTo(today) < 0;

/// Con qué billetes te pueden pagar [total]: el exacto y los siguientes redondos
/// (85 → 85, 100, 200, 500, 1000). Para calcular el cambio con un toque.
List<int> cashOptions(double total) {
  final t = total.ceil();
  if (t <= 0) return const [];
  final out = <int>{t};
  for (final step in const [50, 100]) {
    out.add(((t + step - 1) ~/ step) * step);
  }
  for (final bill in const [200, 500, 1000]) {
    if (bill > t) out.add(bill);
  }
  return (out.toList()..sort()).take(5).toList();
}

/// Lo que llevas, listo para guardar: sin panes en 0, y en los panes con
/// sabores solo los sabores que sí llevas (la cantidad es la suma).
List<MarketItem> cleanMarketItems(Iterable<MarketItem> items) {
  final out = <MarketItem>[];
  for (final it in items) {
    if (!it.hasFlavors) {
      if (it.qty > 0) out.add(it);
      continue;
    }
    final f = {
      for (final e in it.flavors!.entries)
        if (e.value > 0) e.key: e.value,
    };
    if (f.isEmpty) continue;
    out.add(MarketItem(
      productId: it.productId,
      name: it.name,
      price: it.price,
      imageUrl: it.imageUrl,
      qty: f.values.fold(0, (a, b) => a + b),
      flavors: f,
    ));
  }
  return out;
}
