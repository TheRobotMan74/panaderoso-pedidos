import '../models.dart';
import 'day_route.dart';
import 'insumos.dart';
import 'sales.dart';
import 'schedule.dart';
import 'units.dart';

export 'units.dart';

/// Ganancia real: lo vendido menos lo que cuesta hacer el pan (insumos) y,
/// si quieres, la gasolina del reparto.
///
/// El dueño pone cuánto le cuesta hacer una pieza de cada pan (y un vaso de
/// café del mercadito), a mano o con la calculadora de receta. Todo va en el
/// documento config/costos (solo lo lee el dueño; ver firestore.rules):
///
/// ```
/// items: { <productId>: { nombre, historial: [{desde: 'AAAA-MM-DD', costo, receta?}], receta: {...} } }
/// gasolina: true/false        (restar la gasolina; sin el campo = sí)
/// gasolinaPorKm: 4.0          (sin el campo = el precio por km del envío)
/// ```
///
/// Cada costo guarda desde qué día cuenta: si la harina sube y cambias el costo,
/// lo que ya vendiste se queda con el costo de antes. Lo vendido antes del
/// primer costo que pusiste usa ese primer costo.
///
/// Si el costo sale de una receta con insumos del catálogo (logic/insumos.dart),
/// ese renglón del historial lleva su receta y el costo se saca con el precio que
/// tenía cada insumo ese día: al anotar una compra, el costo del pan se mueve solo.
/// "costo" es entonces solo el de cuando se guardó, por si falta el catálogo.

/// Un insumo de la receta: lo que pagas por el paquete y cuánto usas en una tanda.
/// "Compro 1 kg de mantequilla a $180 y uso 250 g" → $45.
///
/// Con [supplyId] es un insumo del catálogo: su precio sale de ahí (la última
/// compra) y lo de "compro" es solo una copia de cuando se guardó.
class Ingredient {
  final String? supplyId;
  final String name;
  final double buyQty;
  final CostUnit buyUnit;
  final double buyPrice;
  final double useQty;
  final CostUnit useUnit;

  const Ingredient({
    this.supplyId,
    this.name = '',
    this.buyQty = 1,
    this.buyUnit = CostUnit.kg,
    this.buyPrice = 0,
    this.useQty = 0,
    this.useUnit = CostUnit.g,
  });

  /// Usa [useQty] de un insumo del catálogo, con el precio que tiene hoy.
  factory Ingredient.of(
    Supply s, {
    required double useQty,
    required CostUnit useUnit,
    required SupplyBook book,
  }) => Ingredient(
    supplyId: s.id,
    name: s.name,
    buyQty: s.packSize,
    buyUnit: s.unit,
    buyPrice: (book.priceOf(s.id) ?? 0) * s.packSize,
    useQty: useQty,
    useUnit: useUnit.family == s.unit.family ? useUnit : s.unit,
  );

  /// Lo que usas en una tanda, en la unidad chica.
  double get useBase => useQty * useUnit.factor;

  /// Lo que cuesta lo que usas en una tanda. Null si falta algún dato.
  double? get cost {
    if (buyQty <= 0 || buyPrice < 0 || useQty < 0 || buyUnit.family != useUnit.family) return null;
    return buyPrice * useBase / (buyQty * buyUnit.factor);
  }

  /// Lo que cuesta con el precio del catálogo en [date] (sin fecha: hoy). Si no es
  /// del catálogo, o ahí no tiene precio, el que traía guardado.
  double? costOn(SupplyBook? book, [String? date]) {
    final id = supplyId;
    final per = id == null ? null : book?.priceOf(id, date);
    return per == null || useQty < 0 ? cost : per * useBase;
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
      supplyId: supplyId,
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
      supplyId: m['insumo'] as String?,
      name: m['nombre'] as String? ?? '',
      buyQty: (m['compra'] as num?)?.toDouble() ?? 1,
      buyUnit: bu,
      buyPrice: (m['precio'] as num?)?.toDouble() ?? 0,
      useQty: (m['usa'] as num?)?.toDouble() ?? 0,
      useUnit: uu.family == bu.family ? uu : bu.small,
    );
  }

  Map<String, dynamic> toMap() => {
    'insumo': ?supplyId,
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

  /// Gas, luz y merma de la tanda, en pesos (no salen del inventario).
  final double extra;
  const Recipe({this.pieces = 0, this.ingredients = const [], this.extra = 0});

  /// Lo que cuesta la tanda (solo los insumos que tienen todos sus datos), con los
  /// precios del catálogo en [date] (sin fecha: hoy).
  double batchCostOn(SupplyBook? book, [String? date]) =>
      ingredients.fold(extra, (s, i) => s + (i.costOn(book, date) ?? 0));

  double get batchCost => batchCostOn(null);

  /// Costo por pieza. Null si no se puede sacar (sin piezas o sin insumos con costo).
  double? perPieceOn(SupplyBook? book, [String? date]) {
    if (pieces <= 0 || !ingredients.any((i) => (i.costOn(book, date) ?? 0) > 0)) return null;
    return batchCostOn(book, date) / pieces;
  }

  double? get perPiece => perPieceOn(null);

  /// Usa insumos del catálogo (su costo se mueve con las compras y baja el inventario).
  bool get linked => ingredients.any((i) => i.supplyId != null);

  /// Lo que gasta una pieza de cada insumo del catálogo (unidad chica).
  Map<String, double> get usePerPiece {
    if (pieces <= 0) return const {};
    final out = <String, double>{};
    for (final i in ingredients) {
      final id = i.supplyId;
      if (id == null || i.useBase <= 0) continue;
      out.update(id, (v) => v + i.useBase / pieces, ifAbsent: () => i.useBase / pieces);
    }
    return out;
  }

  /// Insumos que no tienen precio en el catálogo ni guardado.
  List<Ingredient> missingPrices(SupplyBook? book) => [
    for (final i in ingredients)
      if (i.useQty > 0 && (i.costOn(book) ?? 0) <= 0) i,
  ];

  bool get isEmpty =>
      pieces <= 0 &&
      extra <= 0 &&
      ingredients.every((i) => i.supplyId == null && i.name.trim().isEmpty && i.buyPrice == 0);

  /// Pide lo mismo que [o] (sin fijarse en los precios).
  bool sameAs(Recipe o) {
    if (pieces != o.pieces || (extra - o.extra).abs() >= 0.005) return false;
    if (ingredients.length != o.ingredients.length) return false;
    for (var k = 0; k < ingredients.length; k++) {
      final a = ingredients[k], b = o.ingredients[k];
      if (a.supplyId != b.supplyId || (a.useBase - b.useBase).abs() >= 0.0005) return false;
      if (a.supplyId == null && (a.name != b.name || a.cost != b.cost)) return false;
    }
    return true;
  }

  static Recipe? fromMap(Object? m) {
    if (m is! Map) return null;
    return Recipe(
      pieces: (m['piezas'] as num?)?.toInt() ?? 0,
      ingredients: [
        for (final e in (m['insumos'] as List? ?? const []))
          if (e is Map) Ingredient.fromMap(Map<String, dynamic>.from(e)),
      ],
      extra: (m['otros'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {
    'piezas': pieces,
    'insumos': [
      for (final i in ingredients)
        if (i.supplyId != null || i.name.trim().isNotEmpty || i.buyPrice > 0) i.toMap(),
    ],
    if (extra > 0) 'otros': extra,
  };
}

/// Un costo y desde qué día cuenta.
class CostEntry {
  /// AAAA-MM-DD.
  final String from;
  final double cost;

  /// El costo sale de esta receta, con el precio de los insumos de cada día.
  /// Null = costo fijo, puesto a mano.
  final Recipe? recipe;
  const CostEntry(this.from, this.cost, {this.recipe});

  /// El costo en [date] (sin fecha: hoy).
  double costOn(SupplyBook? book, [String? date]) => recipe?.perPieceOn(book, date) ?? cost;

  bool _sameAs(CostEntry o) {
    final a = recipe, b = o.recipe;
    if (a == null && b == null) return (cost - o.cost).abs() < 0.005;
    return a != null && b != null && a.sameAs(b);
  }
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

  /// El costo como se guardó la última vez. Null = no tiene costo. Para el de hoy,
  /// con los precios de las compras, usa [CostBook.currentOf].
  double? get current => history.isEmpty ? null : history.last.cost;

  /// El costo de hoy sale de la receta (se mueve solo con las compras).
  bool get live => history.isNotEmpty && history.last.recipe != null;

  /// El costo que tenía en [date] (AAAA-MM-DD o id de reparto).
  double? costOn(String date, [SupplyBook? book]) {
    if (history.isEmpty) return null;
    final d = dayDateOf(date);
    var entry = history.first;
    for (final e in history) {
      if (e.from.compareTo(d) > 0) break;
      entry = e;
    }
    return entry.costOn(book, d);
  }

  /// El costo anterior al de hoy (para decir "antes era $X"). Null si no hubo cambio.
  CostEntry? get previous => history.length < 2 ? null : history[history.length - 2];

  /// Con el costo nuevo [cost] puesto desde [today]. Con [everything] se borra
  /// el historial y el costo cuenta para todo (sirve para corregir un error).
  /// Con [follow] el costo sigue a [recipe] y se mueve con las compras.
  ItemCost withCost(
    double cost, {
    required String today,
    bool everything = false,
    String? name,
    Recipe? recipe,
    bool follow = false,
  }) {
    final entry = CostEntry(today, cost, recipe: follow ? recipe : null);
    final List<CostEntry> h;
    if (everything || history.isEmpty) {
      h = [entry];
    } else {
      h = [
        for (final e in history)
          if (e.from.compareTo(today) < 0) e,
      ];
      if (h.isEmpty || !h.last._sameAs(entry)) h.add(entry);
    }
    return ItemCost(id: id, name: name ?? this.name, history: h, recipe: recipe ?? this.recipe);
  }

  factory ItemCost.fromMap(String id, Map<String, dynamic> m) {
    final h = <CostEntry>[
      for (final e in (m['historial'] as List? ?? const []))
        if (e is Map && e['desde'] is String && e['costo'] is num)
          CostEntry(
            e['desde'] as String,
            (e['costo'] as num).toDouble(),
            recipe: Recipe.fromMap(e['receta']),
          ),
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
      for (final e in history) {'desde': e.from, 'costo': e.cost, 'receta': ?e.recipe?.toMap()},
    ],
    if (recipe != null && !recipe!.isEmpty) 'receta': recipe!.toMap(),
  };
}

/// Las recetas sin pan en el catálogo (un pan que todavía no vendes) se guardan
/// junto a los costos, con un id que empieza así.
const looseRecipePrefix = 'receta-';

bool isLooseRecipe(String id) => id.startsWith(looseRecipePrefix);

/// Todos los costos (documento config/costos).
class CostBook {
  final Map<String, ItemCost> items;

  /// Restar la gasolina del reparto.
  final bool gas;

  /// Pesos por km de gasolina. Null = el mismo precio por km del envío (Ajustes → Envío).
  final double? gasPerKm;

  /// El catálogo de insumos, para sacar los costos con los precios de las compras.
  /// Null = todavía no carga (se usan los costos como se guardaron).
  final SupplyBook? supplies;

  const CostBook({this.items = const {}, this.gas = true, this.gasPerKm, this.supplies});

  CostBook withSupplies(SupplyBook? book) =>
      CostBook(items: items, gas: gas, gasPerKm: gasPerKm, supplies: book);

  /// Todavía no hay ningún costo puesto.
  bool get isEmpty => !items.values.any((i) => i.current != null && !isLooseRecipe(i.id));

  ItemCost? operator [](String id) => items[id];

  /// Lo que costaba una pieza de [productId] en [date]. Null = sin costo.
  double? costOf(String productId, String date) => items[productId]?.costOn(date, supplies);

  /// Lo que cuesta hoy una pieza. Null = sin costo.
  double? currentOf(String productId) => items[productId]?.history.lastOrNull?.costOn(supplies);

  /// Recetas de panes que no están en el catálogo, por nombre.
  List<ItemCost> get looseRecipes => [
    for (final i in items.values)
      if (isLooseRecipe(i.id) && i.recipe != null) i,
  ]..sort((a, b) => plainText(a.name).compareTo(plainText(b.name)));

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
