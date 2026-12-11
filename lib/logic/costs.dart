import '../models.dart';
import 'day_route.dart';
import 'sales.dart';
import 'schedule.dart';

/// Ganancia real: lo vendido menos lo que cuesta hacer el pan (insumos) y,
/// si quieres, la gasolina del reparto.
///
/// El dueño pone cuánto le cuesta hacer una pieza de cada pan (y un vaso de
/// café del mercadito), a mano o con la calculadora de receta. Todo va en el
/// documento config/costos (solo lo lee el dueño; ver firestore.rules):
///
/// ```
/// items: { <productId>: { nombre, historial: [{desde: 'AAAA-MM-DD', costo}], receta: {...} } }
/// gasolina: true/false        (restar la gasolina; sin el campo = sí)
/// gasolinaPorKm: 4.0          (sin el campo = el precio por km del envío)
/// ```
///
/// Cada costo guarda desde qué día cuenta: si la harina sube y cambias el costo,
/// lo que ya vendiste se queda con el costo de antes. Lo vendido antes del
/// primer costo que pusiste usa ese primer costo.

/// Unidades de la calculadora de receta.
enum CostUnit { g, kg, ml, l, pza }

const costUnitLabels = {
  CostUnit.g: 'g',
  CostUnit.kg: 'kg',
  CostUnit.ml: 'ml',
  CostUnit.l: 'L',
  CostUnit.pza: 'pza',
};

extension CostUnitX on CostUnit {
  String get label => costUnitLabels[this]!;

  /// Peso, volumen o piezas: solo se convierte dentro de la misma familia.
  int get family => switch (this) {
    CostUnit.g || CostUnit.kg => 0,
    CostUnit.ml || CostUnit.l => 1,
    CostUnit.pza => 2,
  };

  /// Cuánto vale en la unidad chica de su familia (1 kg = 1000 g).
  double get factor => switch (this) {
    CostUnit.kg || CostUnit.l => 1000,
    _ => 1,
  };

  /// Las unidades con las que se puede medir lo que usas si compras en esta.
  List<CostUnit> get sameFamily => [
    for (final u in CostUnit.values)
      if (u.family == family) u,
  ];

  /// La unidad chica de la familia (para lo que usas: compras en kg, usas en g).
  CostUnit get small => sameFamily.first;
}

CostUnit costUnitFrom(Object? v) =>
    CostUnit.values.firstWhere((u) => u.name == v, orElse: () => CostUnit.pza);

/// Un insumo de la receta: lo que pagas por el paquete y cuánto usas en una tanda.
/// "Compro 1 kg de mantequilla a $180 y uso 250 g" → $45.
class Ingredient {
  final String name;
  final double buyQty;
  final CostUnit buyUnit;
  final double buyPrice;
  final double useQty;
  final CostUnit useUnit;

  const Ingredient({
    this.name = '',
    this.buyQty = 1,
    this.buyUnit = CostUnit.kg,
    this.buyPrice = 0,
    this.useQty = 0,
    this.useUnit = CostUnit.g,
  });

  /// Lo que cuesta lo que usas en una tanda. Null si falta algún dato.
  double? get cost {
    if (buyQty <= 0 || buyPrice < 0 || useQty < 0 || buyUnit.family != useUnit.family) return null;
    return buyPrice * (useQty * useUnit.factor) / (buyQty * buyUnit.factor);
  }

  Ingredient copyWith({
    String? name,
    double? buyQty,
    CostUnit? buyUnit,
    double? buyPrice,
    double? useQty,
    CostUnit? useUnit,
  }) {
    final bu = buyUnit ?? this.buyUnit;
    var uu = useUnit ?? this.useUnit;
    // Si cambias la unidad de compra a otra familia, lo que usas se pasa a la chica de esa familia.
    if (uu.family != bu.family) uu = bu.small;
    return Ingredient(
      name: name ?? this.name,
      buyQty: buyQty ?? this.buyQty,
      buyUnit: bu,
      buyPrice: buyPrice ?? this.buyPrice,
      useQty: useQty ?? this.useQty,
      useUnit: uu,
    );
  }

  factory Ingredient.fromMap(Map<String, dynamic> m) {
    final bu = costUnitFrom(m['unidadCompra']);
    final uu = costUnitFrom(m['unidadUsa']);
    return Ingredient(
      name: m['nombre'] as String? ?? '',
      buyQty: (m['compra'] as num?)?.toDouble() ?? 1,
      buyUnit: bu,
      buyPrice: (m['precio'] as num?)?.toDouble() ?? 0,
      useQty: (m['usa'] as num?)?.toDouble() ?? 0,
      useUnit: uu.family == bu.family ? uu : bu.small,
    );
  }

  Map<String, dynamic> toMap() => {
    'nombre': name.trim(),
    'compra': buyQty,
    'unidadCompra': buyUnit.name,
    'precio': buyPrice,
    'usa': useQty,
    'unidadUsa': useUnit.name,
  };
}

/// Una tanda: los insumos que usas y cuántas piezas salen.
class Recipe {
  final int pieces;
  final List<Ingredient> ingredients;
  const Recipe({this.pieces = 0, this.ingredients = const []});

  /// Lo que cuesta la tanda (solo los insumos que tienen todos sus datos).
  double get batchCost => ingredients.fold(0.0, (s, i) => s + (i.cost ?? 0));

  /// Costo por pieza. Null si no se puede sacar (sin piezas o sin insumos con costo).
  double? get perPiece {
    if (pieces <= 0 || !ingredients.any((i) => (i.cost ?? 0) > 0)) return null;
    return batchCost / pieces;
  }

  bool get isEmpty => pieces <= 0 && ingredients.every((i) => i.name.trim().isEmpty && i.buyPrice == 0);

  Recipe copyWith({int? pieces, List<Ingredient>? ingredients}) =>
      Recipe(pieces: pieces ?? this.pieces, ingredients: ingredients ?? this.ingredients);

  static Recipe? fromMap(Object? m) {
    if (m is! Map) return null;
    return Recipe(
      pieces: (m['piezas'] as num?)?.toInt() ?? 0,
      ingredients: [
        for (final e in (m['insumos'] as List? ?? const []))
          if (e is Map) Ingredient.fromMap(Map<String, dynamic>.from(e)),
      ],
    );
  }

  Map<String, dynamic> toMap() => {
    'piezas': pieces,
    'insumos': [
      for (final i in ingredients)
        if (i.name.trim().isNotEmpty || i.buyPrice > 0) i.toMap(),
    ],
  };
}

/// Un costo y desde qué día cuenta.
class CostEntry {
  /// AAAA-MM-DD.
  final String from;
  final double cost;
  const CostEntry(this.from, this.cost);
}

/// Lo que cuesta hacer una pieza de un pan (o un vaso de café).
class ItemCost {
  final String id;

  /// Nombre al guardarlo (por si después se borra del catálogo).
  final String name;

  /// De la más vieja a la más nueva.
  final List<CostEntry> history;
  final Recipe? recipe;

  const ItemCost({required this.id, this.name = '', this.history = const [], this.recipe});

  /// El costo de hoy (el último que pusiste). Null = no tiene costo.
  double? get current => history.isEmpty ? null : history.last.cost;

  /// El costo que tenía en [date] (AAAA-MM-DD o id de reparto).
  double? costOn(String date) {
    if (history.isEmpty) return null;
    final d = dayDateOf(date);
    var cost = history.first.cost;
    for (final e in history) {
      if (e.from.compareTo(d) <= 0) {
        cost = e.cost;
      } else {
        break;
      }
    }
    return cost;
  }

  /// El costo anterior al de hoy (para decir "antes era $X"). Null si no hubo cambio.
  CostEntry? get previous => history.length < 2 ? null : history[history.length - 2];

  /// Con el costo nuevo [cost] puesto desde [today]. Con [everything] se borra
  /// el historial y el costo cuenta para todo (sirve para corregir un error).
  ItemCost withCost(
    double cost, {
    required String today,
    bool everything = false,
    String? name,
    Recipe? recipe,
  }) {
    final List<CostEntry> h;
    if (everything || history.isEmpty) {
      h = [CostEntry(today, cost)];
    } else {
      h = [
        for (final e in history)
          if (e.from.compareTo(today) < 0) e,
      ];
      if (h.isEmpty || (h.last.cost - cost).abs() >= 0.005) h.add(CostEntry(today, cost));
    }
    return ItemCost(id: id, name: name ?? this.name, history: h, recipe: recipe ?? this.recipe);
  }

  factory ItemCost.fromMap(String id, Map<String, dynamic> m) {
    final h = <CostEntry>[
      for (final e in (m['historial'] as List? ?? const []))
        if (e is Map && e['desde'] is String && e['costo'] is num)
          CostEntry(e['desde'] as String, (e['costo'] as num).toDouble()),
    ]..sort((a, b) => a.from.compareTo(b.from));
    return ItemCost(
      id: id,
      name: m['nombre'] as String? ?? '',
      history: h,
      recipe: Recipe.fromMap(m['receta']),
    );
  }

  Map<String, dynamic> toMap() => {
    'nombre': name,
    'historial': [
      for (final e in history) {'desde': e.from, 'costo': e.cost},
    ],
    if (recipe != null && !recipe!.isEmpty) 'receta': recipe!.toMap(),
  };
}

/// Todos los costos (documento config/costos).
class CostBook {
  final Map<String, ItemCost> items;

  /// Restar la gasolina del reparto.
  final bool gas;

  /// Pesos por km de gasolina. Null = el mismo precio por km del envío (Ajustes → Envío).
  final double? gasPerKm;

  const CostBook({this.items = const {}, this.gas = true, this.gasPerKm});

  /// Todavía no hay ningún costo puesto.
  bool get isEmpty => !items.values.any((i) => i.current != null);

  ItemCost? operator [](String id) => items[id];

  /// Lo que costaba una pieza de [productId] en [date]. Null = sin costo.
  double? costOf(String productId, String date) => items[productId]?.costOn(date);

  /// El precio por km que se usa para la gasolina.
  double gasPriceFor(AppConfig cfg) => gasPerKm ?? cfg.shipping.pricePerKm;

  factory CostBook.fromMap(Map<String, dynamic>? m) {
    final raw = m?['items'];
    return CostBook(
      items: {
        if (raw is Map)
          for (final e in raw.entries)
            if (e.key is String && e.value is Map)
              e.key as String: ItemCost.fromMap(e.key as String, Map<String, dynamic>.from(e.value as Map)),
      },
      gas: m?['gasolina'] as bool? ?? true,
      gasPerKm: (m?['gasolinaPorKm'] as num?)?.toDouble(),
    );
  }
}

/// Cuánto deja un pan (o el café) en un periodo.
class ProductProfit {
  final String id;
  final String name;

  /// Todas las piezas que salieron (con las regaladas).
  final int pieces;
  final int gifts;

  /// Lo que se cobró por ellas (sin envío).
  final double money;

  /// Lo que costó hacerlas (todas, también las regaladas). 0 si no tiene costo.
  final double cost;

  /// Tiene costo puesto.
  final bool known;

  /// Es del mercadito (el café), no pan.
  final bool extra;

  const ProductProfit({
    required this.id,
    required this.name,
    this.pieces = 0,
    this.gifts = 0,
    this.money = 0,
    this.cost = 0,
    this.known = false,
    this.extra = false,
  });

  double get profit => money - cost;

  /// Lo que te deja cada pieza en promedio (con las regaladas, que cuestan pero no se cobran).
  double? get profitPerPiece => pieces == 0 || !known ? null : profit / pieces;

  /// Qué parte de lo cobrado te queda (0.7 = te quedas con $70 de cada $100).
  double? get margin => money <= 0 || !known ? null : profit / money;
}

/// La ganancia real de un periodo.
class ProfitStats {
  final SalesPeriod period;

  /// Todo lo vendido (igual que en Ventas: entregado + mercadito, con envíos).
  final double sales;

  /// Insumos de todas las piezas que salieron y tienen costo (también las regaladas y el café).
  final double ingredients;

  /// De esos insumos, los de las piezas regaladas (lealtad, bienvenida y mercadito).
  final double giftIngredients;
  final int giftPieces;

  /// Gasolina aproximada (0 si está apagada).
  final double gas;
  final double gasKm;

  /// Cuántos repartos se contaron para la gasolina.
  final int routes;

  /// La gasolina se está restando.
  final bool gasOn;

  /// Panes que salieron sin costo puesto: nombre → piezas. No se restaron.
  final Map<String, int> missing;

  /// Del que más deja al que menos (los que no tienen costo, al final).
  final List<ProductProfit> products;

  const ProfitStats({
    required this.period,
    this.sales = 0,
    this.ingredients = 0,
    this.giftIngredients = 0,
    this.giftPieces = 0,
    this.gas = 0,
    this.gasKm = 0,
    this.routes = 0,
    this.gasOn = false,
    this.missing = const {},
    this.products = const [],
  });

  /// Lo que te quedó: lo vendido menos insumos y gasolina.
  double get profit => sales - ingredients - gas;

  /// Te quedas con esto de cada peso vendido (0.6 = $60 de cada $100).
  double? get margin => sales <= 0 ? null : profit / sales;

  int get missingPieces => missing.values.fold(0, (a, b) => a + b);

  /// Saca la ganancia de [period] con los mismos pedidos y ventas que Ventas.
  /// [cfg] da el punto de salida y el precio por km (para la gasolina).
  factory ProfitStats.compute({
    required SalesPeriod period,
    required Iterable<BakeryOrder> orders,
    Iterable<MarketSale> sales = const [],
    required CostBook costs,
    AppConfig cfg = const AppConfig(),
  }) {
    double total = 0, ingredients = 0, giftIngredients = 0;
    var giftPieces = 0;
    final missing = <String, int>{};
    final pName = <String, String>{};
    final pPieces = <String, int>{};
    final pGifts = <String, int>{};
    final pMoney = <String, double>{};
    final pCost = <String, double>{};
    final pKnown = <String, bool>{};

    void addItem(OrderItem it, String date) {
      final key = it.productId.isNotEmpty ? it.productId : 'nombre:${it.name.trim().toLowerCase()}';
      final name = it.name.trim().isEmpty ? 'Pan' : it.name.trim();
      pName[key] = name;
      pPieces.update(key, (v) => v + it.qty, ifAbsent: () => it.qty);
      if (it.isGift) {
        pGifts.update(key, (v) => v + it.qty, ifAbsent: () => it.qty);
      } else {
        pMoney.update(key, (v) => v + it.total, ifAbsent: () => it.total);
      }
      final unit = costs.costOf(it.productId, date);
      if (unit == null) {
        pKnown.putIfAbsent(key, () => false);
        missing.update(name, (v) => v + it.qty, ifAbsent: () => it.qty);
        return;
      }
      pKnown[key] = true;
      final c = unit * it.qty;
      ingredients += c;
      pCost.update(key, (v) => v + c, ifAbsent: () => c);
      if (it.isGift) {
        giftIngredients += c;
        giftPieces += it.qty;
      }
    }

    // Repartos del periodo (para la gasolina): id de reparto → pedidos entregados.
    final byRoute = <String, List<BakeryOrder>>{};
    for (final o in orders) {
      if (o.status != OrderStatus.entregado || !period.contains(o.deliveryDate)) continue;
      total += o.total;
      for (final it in o.items) {
        addItem(it, o.deliveryDate);
      }
      if (o.hasLocation) byRoute.putIfAbsent(o.deliveryDate, () => []).add(o);
    }
    for (final s in sales) {
      if (s.cancelled || !period.contains(s.date)) continue;
      total += s.total;
      for (final it in s.items) {
        addItem(it, s.date);
      }
    }

    var meters = 0.0;
    var routes = 0;
    final gasOn = costs.gas;
    if (gasOn) {
      for (final day in byRoute.values) {
        final m = routeMetersFor(day, cfg);
        if (m <= 0) continue;
        meters += m;
        routes++;
      }
    }
    final km = meters / 1000 * cfg.shipping.roadFactor;
    final gas = gasOn ? km * costs.gasPriceFor(cfg) : 0.0;

    final products =
        [
          for (final k in pPieces.keys)
            ProductProfit(
              id: k,
              name: pName[k]!,
              pieces: pPieces[k]!,
              gifts: pGifts[k] ?? 0,
              money: pMoney[k] ?? 0,
              cost: pCost[k] ?? 0,
              known: pKnown[k] ?? false,
              extra: isMarketExtra(k),
            ),
        ]..sort((a, b) {
          if (a.known != b.known) return a.known ? -1 : 1;
          return b.profit.compareTo(a.profit);
        });

    return ProfitStats(
      period: period,
      sales: total,
      ingredients: ingredients,
      giftIngredients: giftIngredients,
      giftPieces: giftPieces,
      gas: gas,
      gasKm: gasOn ? km : 0,
      routes: routes,
      gasOn: gasOn,
      missing: missing,
      products: products,
    );
  }
}

/// Rutas ya medidas: la pantalla se redibuja seguido y en "Año" hay muchos repartos.
final _routeMeters = <String, double>{};

/// Metros en línea recta de un reparto: la ruta que arma la app (la más corta,
/// respetando horarios) desde el punto de salida, y de regreso si así está en
/// Ajustes. Los días de punto fijo dan ida y vuelta al lugar.
double routeMetersFor(List<BakeryOrder> delivered, AppConfig cfg) {
  final key = [
    cfg.baseLat,
    cfg.baseLng,
    cfg.routeReturn,
    for (final o in delivered) '${o.id}/${o.slot}/${o.lat}/${o.lng}',
  ].join('|');
  final hit = _routeMeters[key];
  if (hit != null) return hit;
  final m = dayRouteMeters(autoRoute(delivered, cfg), cfg);
  if (_routeMeters.length > 600) _routeMeters.clear();
  _routeMeters[key] = m;
  return m;
}

/// "$9.50", "$12" (con centavos solo si hacen falta).
String moneyCents(num v) {
  final neg = v < 0;
  final a = v.abs();
  final cents = (a * 100).round();
  final whole = cents ~/ 100;
  final rest = cents % 100;
  final w = whole.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${neg ? '-' : ''}\$$w${rest == 0 ? '' : '.${rest.toString().padLeft(2, '0')}'}';
}

/// Lee un número escrito por el dueño ("9.50", "9,5", "$9"). Null si no es número.
double? parseMoney(String text) {
  final t = text.replaceAll(r'$', '').replaceAll(' ', '').trim();
  if (t.isEmpty) return null;
  // "1,250.50" → 1250.50; "9,5" → 9.5
  final normalized = t.contains('.') ? t.replaceAll(',', '') : t.replaceAll(',', '.');
  final v = double.tryParse(normalized);
  return v == null || v < 0 || v.isNaN || v.isInfinite ? null : v;
}
