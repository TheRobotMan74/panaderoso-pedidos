import 'schedule.dart';
import 'units.dart';

/// Insumos: lo que compra el dueño para hacer pan (harina, margarina, bolsas…),
/// cuánto cuesta y cuánto queda. Solo lo ve el dueño (firestore.rules).
///
/// - `insumos/{id}`: el catálogo, con el último conteo de cada uno.
/// - `compras/{id}`: cada compra. Sube el inventario y pone el precio nuevo.
/// - `mermas/{id}`: pan que se horneó y no se vendió (también gastó insumos).
///
/// Nada de lo que se calcula se guarda: el precio de hoy sale de la última compra
/// y lo que queda sale del último conteo + compras − pan que salió (ver
/// logic/inventory.dart). Así, corregir o borrar una compra, cancelar un pedido
/// o cambiar una receta arregla solo el inventario y los costos.

/// Fecha de los precios que cuentan "desde siempre".
const alwaysDate = '2000-01-01';

/// El precio de un insumo y desde qué día cuenta.
class PricePoint {
  /// AAAA-MM-DD.
  final String date;

  /// Para ordenar los del mismo día (milisegundos).
  final int at;

  /// Pesos por unidad chica (por g, ml o pza).
  final double perUnit;

  /// Viene de una compra (si no, lo puso el dueño a mano).
  final bool bought;

  const PricePoint({required this.date, this.at = 0, required this.perUnit, this.bought = false});

  static int compare(PricePoint a, PricePoint b) {
    final c = a.date.compareTo(b.date);
    return c != 0 ? c : a.at.compareTo(b.at);
  }
}

/// Un precio puesto a mano (sin compra): lo que cuesta una presentación.
class ManualPrice {
  final String date;
  final int at;
  final double price;

  /// Cuánto trae la presentación, en la unidad chica.
  final double content;

  const ManualPrice({this.date = alwaysDate, this.at = 0, required this.price, required this.content});

  static ManualPrice? fromMap(Object? m) {
    if (m is! Map) return null;
    final price = m['precio'], content = m['contenido'];
    if (price is! num || content is! num || content <= 0) return null;
    return ManualPrice(
      date: m['desde'] as String? ?? alwaysDate,
      at: (m['at'] as num?)?.toInt() ?? 0,
      price: price.toDouble(),
      content: content.toDouble(),
    );
  }

  Map<String, dynamic> toMap() => {'desde': date, 'at': at, 'precio': price, 'contenido': content};
}

/// Lo que había de un insumo cuando el dueño lo contó.
class StockCount {
  /// En la unidad chica.
  final double qty;

  /// Día del conteo (AAAA-MM-DD) y la hora, en milisegundos.
  final String date;
  final int at;

  /// Hasta qué día ya estaba horneado el pan cuando se contó. Los insumos de
  /// esos panes ya no estaban en el conteo, así que no se vuelven a restar
  /// cuando se entregan (se hornea un día antes).
  final String bakedThrough;

  const StockCount({required this.qty, required this.date, required this.at, required this.bakedThrough});

  static StockCount? fromMap(Object? m) {
    if (m is! Map) return null;
    final qty = m['cantidad'], date = m['fecha'];
    if (qty is! num || date is! String) return null;
    return StockCount(
      qty: qty.toDouble(),
      date: date,
      at: (m['at'] as num?)?.toInt() ?? 0,
      bakedThrough: m['horneadoHasta'] as String? ?? date,
    );
  }

  Map<String, dynamic> toMap() => {'cantidad': qty, 'fecha': date, 'at': at, 'horneadoHasta': bakedThrough};
}

/// Categorías que ya vienen puestas (se puede escribir otra).
const supplyCategories = [
  'Harinas',
  'Azúcares',
  'Levaduras y polvos',
  'Lácteos',
  'Grasas',
  'Huevo',
  'Chocolate',
  'Rellenos y frutas',
  'Quesos y carnes frías',
  'Saborizantes y especias',
  'Agua y otros',
  'Empaque',
];

/// Un insumo del catálogo.
class Supply {
  final String id;
  final String name;
  final String category;

  /// La unidad chica en la que se guarda todo: g, ml o pza.
  final CostUnit unit;

  /// Cómo se compra ("Barra 1 kg") y cuánto trae, en la unidad chica.
  final String packName;
  final double packSize;

  /// Precios puestos a mano. Los de las compras van aparte (ver [Purchase]).
  final List<ManualPrice> prices;

  /// Avisar cuando quede menos de esto (unidad chica). 0 = no avisar.
  final double minimum;
  final StockCount? count;

  const Supply({
    required this.id,
    required this.name,
    this.category = '',
    this.unit = CostUnit.g,
    this.packName = '',
    this.packSize = 1000,
    this.prices = const [],
    this.minimum = 0,
    this.count,
  });

  /// "Barra 1 kg", o "1 kg" si no le puso nombre.
  String get packLabel => packName.trim().isNotEmpty ? packName.trim() : qtyLabel(packSize, unit);

  Supply copyWith({
    String? name,
    String? category,
    CostUnit? unit,
    String? packName,
    double? packSize,
    List<ManualPrice>? prices,
    double? minimum,
    StockCount? count,
  }) => Supply(
    id: id,
    name: name ?? this.name,
    category: category ?? this.category,
    unit: unit ?? this.unit,
    packName: packName ?? this.packName,
    packSize: packSize ?? this.packSize,
    prices: prices ?? this.prices,
    minimum: minimum ?? this.minimum,
    count: count ?? this.count,
  );

  factory Supply.fromMap(String id, Map<String, dynamic> m) => Supply(
    id: id,
    name: m['nombre'] as String? ?? '',
    category: m['categoria'] as String? ?? '',
    unit: costUnitFrom(m['unidad']).small,
    packName: m['presentacion'] as String? ?? '',
    packSize: switch (m['contenido']) {
      final num v when v > 0 => v.toDouble(),
      _ => 1,
    },
    prices: [for (final p in (m['precios'] as List? ?? const [])) ?ManualPrice.fromMap(p)],
    minimum: (m['minimo'] as num?)?.toDouble() ?? 0,
    count: StockCount.fromMap(m['conteo']),
  );

  Map<String, dynamic> toMap() => {
    'nombre': name.trim(),
    'categoria': category.trim(),
    'unidad': unit.name,
    'presentacion': packName.trim(),
    'contenido': packSize,
    'precios': [for (final p in prices) p.toMap()],
    'minimo': minimum,
    'conteo': ?count?.toMap(),
  };
}

/// Una compra de un insumo.
class Purchase {
  final String id;
  final String supplyId;

  /// Nombre al comprarlo (por si después se borra del catálogo).
  final String supplyName;

  /// AAAA-MM-DD.
  final String date;

  /// Cuándo se anotó, en milisegundos (ordena las del mismo día).
  final int at;

  /// Cuántas presentaciones y cuánto trae cada una (unidad chica).
  final double packs;
  final double packSize;

  /// Lo que se pagó por todo.
  final double total;
  final String store;
  final String note;

  const Purchase({
    required this.id,
    required this.supplyId,
    this.supplyName = '',
    required this.date,
    this.at = 0,
    this.packs = 1,
    this.packSize = 0,
    this.total = 0,
    this.store = '',
    this.note = '',
  });

  /// Lo que entró al inventario (unidad chica).
  double get qty => packs * packSize;

  /// Pesos por unidad chica. Null si falta algún dato.
  double? get perUnit => qty <= 0 || total <= 0 ? null : total / qty;

  /// Lo que costó cada presentación.
  double? get perPack => packs <= 0 ? null : total / packs;

  factory Purchase.fromMap(String id, Map<String, dynamic> m) => Purchase(
    id: id,
    supplyId: m['insumo'] as String? ?? '',
    supplyName: m['nombre'] as String? ?? '',
    date: m['fecha'] as String? ?? '',
    at: (m['at'] as num?)?.toInt() ?? 0,
    packs: (m['cantidad'] as num?)?.toDouble() ?? 0,
    packSize: (m['contenido'] as num?)?.toDouble() ?? 0,
    total: (m['total'] as num?)?.toDouble() ?? 0,
    store: m['tienda'] as String? ?? '',
    note: m['nota'] as String? ?? '',
  );

  Map<String, dynamic> toMap() => {
    'insumo': supplyId,
    'nombre': supplyName.trim(),
    'fecha': date,
    'at': at,
    'cantidad': packs,
    'contenido': packSize,
    'total': total,
    'tienda': store.trim(),
    'nota': note.trim(),
  };

  /// De la más nueva a la más vieja.
  static int newestFirst(Purchase a, Purchase b) {
    final c = b.date.compareTo(a.date);
    return c != 0 ? c : b.at.compareTo(a.at);
  }
}

/// Pan que se horneó y no se vendió: también gastó insumos.
class Waste {
  final String id;

  /// Día para el que se horneó (AAAA-MM-DD).
  final String date;
  final int at;

  /// Id del pan → piezas, y su nombre.
  final Map<String, int> pieces;
  final Map<String, String> names;

  /// Si es lo que sobró de un mercadito, cuál (para no anotarlo dos veces).
  final String? marketId;

  const Waste({
    required this.id,
    required this.date,
    this.at = 0,
    this.pieces = const {},
    this.names = const {},
    this.marketId,
  });

  int get total => pieces.values.fold(0, (a, b) => a + b);

  factory Waste.fromMap(String id, Map<String, dynamic> m) {
    final pieces = <String, int>{}, names = <String, String>{};
    for (final e in (m['panes'] as List? ?? const [])) {
      if (e is! Map) continue;
      final pid = e['id'], n = e['piezas'];
      if (pid is! String || pid.isEmpty || n is! num || n <= 0) continue;
      pieces.update(pid, (v) => v + n.toInt(), ifAbsent: n.toInt);
      names[pid] = e['nombre'] as String? ?? '';
    }
    return Waste(
      id: id,
      date: m['fecha'] as String? ?? '',
      at: (m['at'] as num?)?.toInt() ?? 0,
      pieces: pieces,
      names: names,
      marketId: m['mercadito'] as String?,
    );
  }

  Map<String, dynamic> toMap() => {
    'fecha': date,
    'at': at,
    'panes': [
      for (final e in pieces.entries)
        if (e.value > 0) {'id': e.key, 'nombre': names[e.key] ?? '', 'piezas': e.value},
    ],
    'mercadito': ?marketId,
  };
}

/// El catálogo con sus compras: de aquí salen los precios.
class SupplyBook {
  final Map<String, Supply> supplies;

  /// De la más nueva a la más vieja.
  final List<Purchase> purchases;
  final Map<String, List<PricePoint>> _prices;

  SupplyBook._(this.supplies, this.purchases, this._prices);

  factory SupplyBook({Iterable<Supply> supplies = const [], Iterable<Purchase> purchases = const []}) {
    final byId = {for (final s in supplies) s.id: s};
    final list = purchases.toList()..sort(Purchase.newestFirst);
    final prices = <String, List<PricePoint>>{};
    for (final s in byId.values) {
      for (final p in s.prices) {
        if (p.price <= 0 || p.content <= 0) continue;
        prices
            .putIfAbsent(s.id, () => [])
            .add(PricePoint(date: p.date, at: p.at, perUnit: p.price / p.content));
      }
    }
    for (final c in list) {
      final per = c.perUnit;
      if (per == null) continue;
      prices
          .putIfAbsent(c.supplyId, () => [])
          .add(PricePoint(date: c.date, at: c.at, perUnit: per, bought: true));
    }
    for (final l in prices.values) {
      l.sort(PricePoint.compare);
    }
    return SupplyBook._(byId, list, prices);
  }

  static final empty = SupplyBook();

  bool get isEmpty => supplies.isEmpty;

  Supply? operator [](String id) => supplies[id];

  /// Los precios de un insumo, del más viejo al más nuevo.
  List<PricePoint> pricesOf(String id) => _prices[id] ?? const [];

  /// Pesos por unidad chica en [date] (sin fecha: hoy, el último que hay). Antes
  /// del primer precio cuenta ese primero. Null = no tiene precio.
  double? priceOf(String id, [String? date]) {
    final list = pricesOf(id);
    if (list.isEmpty) return null;
    if (date == null) return list.last.perUnit;
    final d = dayDateOf(date);
    var out = list.first.perUnit;
    for (final p in list) {
      if (p.date.compareTo(d) > 0) break;
      out = p.perUnit;
    }
    return out;
  }

  /// Lo que cuesta hoy una presentación.
  double? packPriceOf(String id) {
    final per = priceOf(id), s = supplies[id];
    return per == null || s == null ? null : per * s.packSize;
  }

  /// Cuánto cambió el precio en la última compra (0.10 = subió 10%). Solo entre
  /// compras: el precio puesto a mano es un aproximado. Null si no hay dos.
  double? lastChangeOf(String id) {
    final b = [
      for (final p in pricesOf(id))
        if (p.bought) p,
    ];
    if (b.length < 2) return null;
    final before = b[b.length - 2].perUnit;
    return before <= 0 ? null : b.last.perUnit / before - 1;
  }

  /// Lo que cambió esa compra contra la compra anterior del mismo insumo.
  double? changeOf(Purchase c) {
    final per = c.perUnit;
    if (per == null) return null;
    var found = false;
    for (final o in purchases) {
      if (o.supplyId != c.supplyId) continue;
      if (o.id == c.id) {
        found = true;
        continue;
      }
      final before = o.perUnit;
      if (found && before != null) return per / before - 1;
    }
    return null;
  }

  List<Purchase> purchasesOf(String id) => [
    for (final p in purchases)
      if (p.supplyId == id) p,
  ];

  /// Tiendas donde ya compró, la más reciente primero.
  List<String> get stores {
    final seen = <String>{};
    return [
      for (final p in purchases)
        if (p.store.trim().isNotEmpty && seen.add(p.store.trim().toLowerCase())) p.store.trim(),
    ];
  }

  /// Categorías en uso, en el orden de siempre y luego las que escribió el dueño.
  List<String> get categories {
    final used = {for (final s in supplies.values) s.category.trim()};
    final extra = used.where((c) => c.isNotEmpty && !supplyCategories.contains(c)).toList()..sort();
    return [
      for (final c in supplyCategories)
        if (used.contains(c)) c,
      ...extra,
      if (used.contains('')) '',
    ];
  }

  /// Por nombre, sin importar acentos ni mayúsculas.
  List<Supply> get byName =>
      supplies.values.toList()..sort((a, b) => plainText(a.name).compareTo(plainText(b.name)));

  /// Cómo quedaría todo con esta compra (para enseñar antes de guardar).
  SupplyBook withPurchase(Purchase c) => SupplyBook(
    supplies: supplies.values,
    purchases: [
      for (final p in purchases)
        if (p.id != c.id) p,
      c,
    ],
  );
}

/// Minúsculas y sin acentos, para buscar y comparar nombres.
String plainText(String s) {
  const from = 'áéíóúüñ', to = 'aeiouun';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().trim().split('')) {
    final i = from.indexOf(ch);
    b.write(i < 0 ? ch : to[i]);
  }
  return b.toString();
}

/// "Crema para batir (Vaquita)" → "crema-para-batir-vaquita".
String slugOf(String name) =>
    plainText(name).replaceAll(RegExp('[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');

/// Id para un insumo nuevo: su nombre, y si ya existe, con un número.
String newSupplyId(String name, Iterable<String> taken) {
  final slug = slugOf(name);
  final base = slug.isEmpty ? 'insumo' : slug;
  final used = taken.toSet();
  if (!used.contains(base)) return base;
  for (var n = 2; ; n++) {
    if (!used.contains('$base-$n')) return '$base-$n';
  }
}
