import '../models.dart';
import 'insumos.dart';
import 'sales.dart';
import 'schedule.dart';

/// Dinero: todo lo que entra y sale, de la panadería y personal. Solo lo ve el dueño.
///
/// - `movimientos/{id}`: lo que se anota a mano (gasolina, comida, sueldo…).
/// - Las compras de insumos (`compras/{id}`) salen solas como gasto de la panadería:
///   se anotan una vez y suben el inventario, el costo del pan y esta cuenta.
/// - El pan cobrado (pedidos entregados y mercadito) entra solo.
///
/// Aquí es dinero que entró y salió. La ganancia de cada pan (lo vendido menos lo
/// que cuesta hacerlo) está en Ventas y no cambia con lo que se anota aquí.

enum MoneyKind { gasto, ingreso }

enum MoneyScope { panaderia, personal }

const moneyScopeLabels = {MoneyScope.panaderia: 'Panadería', MoneyScope.personal: 'Personal'};
const moneyScopeEmoji = {MoneyScope.panaderia: '🥐', MoneyScope.personal: '🙋'};

/// La categoría de las compras que suben el inventario.
const suppliesCategory = 'Insumos';
const otherCategory = 'Otros';

/// Las categorías de siempre (se puede escribir otra) con su dibujito.
const expenseCategories = {
  'Comida': '🍔',
  'Transporte': '⛽',
  'Servicios': '💡',
  'Hogar': '🏠',
  'Salud': '💊',
  'Salidas': '🎉',
  'Ropa y cuidado': '🧴',
  'Electrónica': '🔌',
  'Préstamos y pagos': '🤝',
  suppliesCategory: '📦',
  'Equipo': '🔧',
  'Publicidad': '📣',
  otherCategory: '📝',
};

const incomeCategories = {
  'Sueldo': '💼',
  'Venta por fuera': '💵',
  'Trabajos': '🛠️',
  'Regalo o apoyo': '🎁',
  'Préstamos y pagos': '🤝',
  otherCategory: '📝',
};

Map<String, String> categoriesOf(MoneyKind k) => k == MoneyKind.gasto ? expenseCategories : incomeCategories;

String categoryEmoji(String category, MoneyKind kind) =>
    categoriesOf(kind)[category] ?? expenseCategories[category] ?? incomeCategories[category] ?? '🏷️';

/// Las que casi siempre son de la panadería.
const _bakeryCategories = {suppliesCategory, 'Equipo', 'Publicidad'};

/// Algo que se anotó a mano.
class Movement {
  final String id;
  final MoneyKind kind;
  final MoneyScope scope;
  final double amount;
  final String concept;
  final String category;

  /// AAAA-MM-DD.
  final String date;

  /// Cuándo se anotó, en milisegundos (ordena los del mismo día).
  final int at;

  const Movement({
    required this.id,
    required this.kind,
    required this.scope,
    required this.amount,
    this.concept = '',
    this.category = otherCategory,
    required this.date,
    this.at = 0,
  });

  /// Lo que se enseña: el concepto, o la categoría si no se escribió nada.
  String get title => concept.trim().isEmpty ? category : concept.trim();

  factory Movement.fromMap(String id, Map<String, dynamic> m) => Movement(
    id: id,
    kind: m['tipo'] == 'ingreso' ? MoneyKind.ingreso : MoneyKind.gasto,
    scope: m['de'] == 'panaderia' ? MoneyScope.panaderia : MoneyScope.personal,
    amount: (m['monto'] as num?)?.toDouble() ?? 0,
    concept: m['concepto'] as String? ?? '',
    category: switch (m['categoria']) {
      final String c when c.trim().isNotEmpty => c.trim(),
      _ => otherCategory,
    },
    date: m['fecha'] as String? ?? '',
    at: (m['at'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toMap() => {
    'tipo': kind.name,
    'de': scope.name,
    'monto': amount,
    'concepto': concept.trim(),
    'categoria': category.trim(),
    'fecha': date,
    'at': at,
  };
}

/// Un insumo dentro de un ticket: la compra y, si nunca se había contado, lo que quedaba.
class TicketLine {
  final Supply supply;
  final Purchase purchase;
  final StockCount? before;
  const TicketLine({required this.supply, required this.purchase, this.before});

  /// Con la fecha y la hora del ticket (se pueden cambiar después de agregar el insumo).
  TicketLine onDate(String date, {required String id, required int at, String store = ''}) => TicketLine(
    supply: supply,
    purchase: Purchase.fromMap(id, {
      ...purchase.toMap(),
      'fecha': date,
      'at': at,
      if (purchase.store.trim().isEmpty) 'tienda': store,
    }),
    before: before == null ? null : StockCount(qty: before!.qty, date: date, at: at - 1, bakedThrough: date),
  );
}

/// Arma lo que se guarda: cada insumo como compra (una sola vez, con la fecha del
/// ticket) y lo que sobra del [total] como movimiento. Si todo fue insumo, no hay
/// movimiento: así nada se cuenta doble.
({Movement? movement, List<TicketLine> lines}) composeTicket({
  required MoneyKind kind,
  required MoneyScope scope,
  required String concept,
  required String category,
  required String date,
  required double total,
  List<TicketLine> lines = const [],
  required SupplyBook book,
  required int at,
  required String Function() newMovementId,
  required String Function() newPurchaseId,
  Movement? current,
}) {
  // "Súper 1800" con insumos: es la tienda. "harina 450" no.
  final store = concept.isEmpty || suppliesLike(concept, book).isNotEmpty ? '' : concept;
  final rest = _cents(total - lines.fold(0, (s, l) => s + l.purchase.total));
  return (
    movement: rest <= 0
        ? null
        : Movement(
            id: current?.id ?? newMovementId(),
            kind: kind,
            scope: scope,
            amount: rest,
            concept: concept,
            category: category,
            date: date,
            at: current?.at ?? at,
          ),
    // Separados por 2 ms: cabe el conteo de "lo que quedaba" antes de cada compra.
    lines: [
      for (final (i, l) in lines.indexed) l.onDate(date, id: newPurchaseId(), at: at + 2 * i, store: store),
    ],
  );
}

// ---------- Leer lo que se escribe ----------

/// Lo que se entendió de un renglón: "gasolina 500" → gasolina, $500.
typedef QuickNote = ({String concept, double? amount});

final _multiply = RegExp(
  r'(?<![\w.,])\$?(\d+(?:[.,]\d+)?)\s*[x×*]\s*\$?(\d+(?:[.,]\d+)?)(?![\w])',
  caseSensitive: false,
);
final _number = RegExp(r'(?<![\w.,])(\$\s*)?(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:[.,]\d+)?)(?![\d])');

/// Lo que va después de un número y dice que no es dinero ("10 kg", "3 piezas").
final _unitAfter = RegExp(
  r'^\s*(kgs?|kilos?|grs?|gramos?|g|ml|lts?|litros?|l|pzas?|piezas?|cajas?|bolsas?|paquetes?|%|cm|mm|m|gb|w|v|a)(?![a-záéíóúñ])',
  caseSensitive: false,
);
final _pesosAfter = RegExp(r'^\s*(pesos?|varos?|baros?|mxn|\$)(?![a-záéíóúñ])', caseSensitive: false);
final _milAfter = RegExp(r'^\s*mil(?![a-záéíóúñ])', caseSensitive: false);
final _kAtEnd = RegExp(r'^k\s*$', caseSensitive: false);

double? _toNumber(String t) {
  // "1,250.50" y "1,250" → miles; "9,5" → decimal.
  final thousands = RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(t);
  return double.tryParse(thousands ? t.replaceAll(',', '') : t.replaceAll(',', '.'));
}

/// Separa el monto de lo demás. Entiende "gasolina 500", "500 de gasolina",
/// "$1,250 luz", "pago 3 mil", "2 cafés 90" (el último número es el precio),
/// "donas 4 x 20" (multiplica) y no confunde "harina 10 kg 230".
QuickNote readQuickNote(String text) {
  final t = text.trim();
  if (t.isEmpty) return (concept: '', amount: null);

  String without(int start, int end) {
    var s = '${t.substring(0, start)} ${t.substring(end)}';
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    // "500 de gasolina" → "gasolina"; "gasolina por 500" → "gasolina".
    s = s.replaceFirst(RegExp(r'^(de|del|en|por|para)\s+', caseSensitive: false), '');
    s = s.replaceFirst(RegExp(r'\s+(de|por|a|en|son|fueron|=)$', caseSensitive: false), '');
    return s.replaceAll(RegExp(r'^[+\-=,:\s]+|[+\-=,:\s]+$'), '');
  }

  ({int start, int end, double value})? best;
  var bestRank = -1;
  for (final m in _number.allMatches(t)) {
    final v = _toNumber(m.group(2)!);
    if (v == null) continue;
    var end = m.end, value = v;
    var rest = t.substring(end);
    var rank = 1;
    if (_milAfter.matchAsPrefix(rest) case final x?) {
      value *= 1000;
      end += x.end;
      rest = t.substring(end);
    } else if (_kAtEnd.matchAsPrefix(rest) case final x?) {
      value *= 1000;
      end += x.end;
      rest = t.substring(end);
    }
    if (_pesosAfter.matchAsPrefix(rest) case final x?) {
      end += x.end;
      rank = 3;
    } else if (m.group(1) != null) {
      rank = 3;
    } else if (_unitAfter.hasMatch(rest) || RegExp(r'^[a-záéíóúñ]', caseSensitive: false).hasMatch(rest)) {
      continue;
    } else if (m.start == 0 && RegExp(r'^\s+(de|en|por)\s', caseSensitive: false).hasMatch(rest)) {
      rank = 2;
    }
    // Entre iguales, el último: "2 cafés 90" son $90.
    if (rank >= bestRank) {
      bestRank = rank;
      best = (start: m.start, end: end, value: value);
    }
  }

  // "4 x 20" se multiplica, si no viene después un precio total.
  for (final m in _multiply.allMatches(t)) {
    if (best != null && best.start >= m.end) continue;
    if (_unitAfter.hasMatch(t.substring(m.end))) continue;
    final a = _toNumber(m.group(1)!), b = _toNumber(m.group(2)!);
    if (a == null || b == null) continue;
    return (concept: without(m.start, m.end), amount: _cents(a * b));
  }
  if (best == null) return (concept: without(0, 0), amount: null);
  return (concept: without(best.start, best.end), amount: best.value > 0 ? _cents(best.value) : null);
}

double _cents(double v) => (v * 100).round() / 100;

/// "Gasolina  moto 2" → "gasolina moto": para reconocer lo que ya se anotó.
String conceptKey(String concept) =>
    plainText(concept).replaceAll(RegExp(r'[^a-z\s]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

const _fillers = {'para', 'pago', 'compra', 'venta', 'unos', 'unas', 'otro', 'otra', 'cosas'};

/// Palabras con las que se comparan dos nombres, sin plural.
Set<String> _keyWords(String s) => {
  for (final w in conceptKey(s).split(' '))
    if (w.length >= 4 && !_fillers.contains(w))
      w.length > 4 && w.endsWith('s') ? w.substring(0, w.length - 1) : w,
};

/// Qué parece ser lo que se escribió.
typedef MoneyGuess = ({MoneyKind kind, MoneyScope scope, String category});

/// Con estas palabras (o si empieza con "+") es dinero que entró.
final _incomeWords = RegExp(
  r'^\+|\b(vend[ií]|vendimos|ventas?|cobr[eé]|sueldo|salario|nomina|quincena|aguinaldo|propinas?|reembolso|'
  r'gan[eé]|ingreso|deposito de|me (pago|pagaron|dio|dieron|deposito|depositaron|regalo|regalaron|presto|prestaron|transfirio|transfirieron))\b',
);

const _incomeHints = {
  'Sueldo': ['sueldo', 'salario', 'nomina', 'quincena', 'aguinaldo'],
  'Venta por fuera': ['vendi', 'venta'],
  'Regalo o apoyo': ['regal', 'apoyo', 'me dio', 'me dieron'],
  'Préstamos y pagos': ['prest'],
  'Trabajos': ['trabajo', 'chamba', 'reparacion', 'proyecto'],
};

/// Se busca al principio de cada palabra. El orden importa: gana la primera.
const _expenseHints = {
  'Transporte': [
    'gasolina', 'uber', 'didi', 'taxi', 'camion', 'estacionamiento', 'caseta', 'llanta', 'afinacion',
    'mecanico', 'refaccion', 'tenencia', 'carro', 'moto', //
  ],
  'Equipo': [
    'charola',
    'molde',
    'horno',
    'batidora',
    'bascula',
    'termometro',
    'vitrina',
    'espatula',
    'emplayadora',
  ],
  'Publicidad': ['sticker', 'volante', 'lona', 'anuncio', 'publicidad', 'imprenta', 'impresion', 'tarjetita'],
  'Servicios': [
    'luz', 'cfe', 'agua', 'internet', 'telefono', 'recarga', 'saldo', 'gas', 'netflix', 'spotify', 'youtube',
    'claude', 'chatgpt', 'icloud', 'telcel', 'at&t', 'renta', 'suscripcion', //
  ],
  'Salud': ['farmacia', 'doctor', 'medic', 'dentista', 'consulta', 'lentes', 'analisis', 'pastilla'],
  'Comida': [
    'comida', 'cena', 'desayuno', 'almuerzo', 'lonche', 'taco', 'cafe', 'super', 'oxxo', 'refresco', 'coca',
    'hamburguesa', 'pizza', 'botana', 'mandado', //
  ],
  'Hogar': ['limpieza', 'detergente', 'mueble', 'ferreteria', 'escoba', 'foco', 'trapo', 'cloro'],
  'Salidas': ['cine', 'salida', 'fiesta', 'concierto', 'regalo', 'cita', 'antro', 'viaje'],
  'Ropa y cuidado': [
    'ropa',
    'zapato',
    'tenis',
    'camisa',
    'pantalon',
    'peluquer',
    'barber',
    'shampoo',
    'desodorante',
  ],
  'Electrónica': ['cable', 'cargador', 'sensor', 'audifono', 'celular', 'aliexpress', 'memoria', 'pila'],
  'Préstamos y pagos': ['prestamo', 'abono', 'deuda', 'mensualidad', 'credito'],
};

String? _hintIn(Map<String, List<String>> hints, String plain) {
  // Las cortas, completas: "agua" no es "aguacate".
  bool has(String w) => w.length > 4
      ? plain.startsWith(w) || plain.contains(' $w')
      : plain.split(RegExp(r'[^a-z0-9&]+')).any((x) => x == w || x == '${w}s');
  for (final MapEntry(key: category, value: words) in hints.entries) {
    if (words.any(has)) return category;
  }
  return null;
}

/// Adivina si es gasto o ingreso, de quién es y su categoría. Primero se fija en lo
/// que ya se anotó con ese nombre (aprende de lo que corriges); si no, en las palabras.
/// Con [book], lo que suena a un insumo tuyo es de la panadería.
MoneyGuess guessMoney(String text, Iterable<Movement> history, {SupplyBook? book}) {
  final note = readQuickNote(text);
  final key = conceptKey(note.concept);
  final plain = plainText(text);
  final income = _incomeWords.hasMatch(plain);

  if (key.isNotEmpty) {
    final words = _keyWords(note.concept);
    Movement? same, similar;
    for (final m in history) {
      if (conceptKey(m.concept) == key) {
        if (same == null || m.at > same.at) same = m;
      } else if (words.isNotEmpty && _keyWords(m.concept).intersection(words).isNotEmpty) {
        if (similar == null || m.at > similar.at) similar = m;
      }
    }
    // Lo parecido solo cuenta si no cambia de gasto a ingreso ("venta de moto" no es "gasolina moto").
    final known = same ?? ((similar?.kind == MoneyKind.ingreso) == income ? similar : null);
    if (known != null) return (kind: known.kind, scope: known.scope, category: known.category);
  }

  if (income) {
    return (
      kind: MoneyKind.ingreso,
      scope: MoneyScope.personal,
      category: _hintIn(_incomeHints, plain) ?? otherCategory,
    );
  }
  final supply = book != null && suppliesLike(note.concept, book, max: 1).isNotEmpty;
  final category = _hintIn(_expenseHints, plain) ?? (supply ? suppliesCategory : otherCategory);
  final bakery = _bakeryCategories.contains(category) || RegExp(r'\bgas (lp|butano)\b').hasMatch(plain);
  return (
    kind: MoneyKind.gasto,
    scope: bakery ? MoneyScope.panaderia : MoneyScope.personal,
    category: category,
  );
}

/// Los insumos que suenan a lo que se escribió ("harina 450" → Harina de trigo),
/// para ofrecer sumarlo al inventario. Lo más, [max].
List<Supply> suppliesLike(String concept, SupplyBook book, {int max = 3}) {
  final words = _keyWords(concept);
  if (words.isEmpty) return const [];
  final found = <(int, Supply)>[];
  for (final s in book.byName) {
    final n = _keyWords(s.name).intersection(words).length;
    if (n > 0) found.add((n, s));
  }
  // Primero los que más se parecen; entre iguales, lo que se compró más reciente.
  final last = {for (final p in book.purchases.reversed) p.supplyId: p.date};
  found.sort((a, b) {
    final c = b.$1.compareTo(a.$1);
    return c != 0 ? c : (last[b.$2.id] ?? '').compareTo(last[a.$2.id] ?? '');
  });
  return [for (final (_, s) in found.take(max)) s];
}

/// Lo que se escribió es solo ese insumo ("harina 450"), no un ticket con más cosas
/// ("Súper 1800", "harina y dulces 500"): entonces el total es lo que costó.
bool isOnlySupply(String concept, Supply s) {
  final words = _keyWords(concept);
  return words.isNotEmpty && _keyWords(s.name).containsAll(words);
}

/// Lo que más se repite en los últimos 90 días, para anotarlo con un toque (con el
/// último monto). Solo lo anotado al menos dos veces.
List<Movement> frequentMovements(Iterable<Movement> all, DateTime now, {int max = 4}) {
  final from = dateKey(DateTime(now.year, now.month, now.day - 90));
  final count = <String, int>{};
  final last = <String, Movement>{};
  for (final m in all) {
    if (m.date.compareTo(from) < 0) continue;
    final k = conceptKey(m.concept);
    if (k.isEmpty) continue;
    final id = '${m.kind.name}|$k';
    count.update(id, (v) => v + 1, ifAbsent: () => 1);
    final l = last[id];
    if (l == null || m.at > l.at) last[id] = m;
  }
  final keys =
      [
        for (final e in count.entries)
          if (e.value >= 2) e.key,
      ]..sort((a, b) {
        final c = count[b]!.compareTo(count[a]!);
        return c != 0 ? c : last[b]!.at.compareTo(last[a]!.at);
      });
  return [for (final k in keys.take(max)) last[k]!];
}

/// Las categorías para escoger, primero las que más se usan para [kind] y [scope].
List<String> sortedCategories(MoneyKind kind, MoneyScope scope, Iterable<Movement> history) {
  final uses = <String, int>{};
  for (final m in history) {
    if (m.kind == kind && m.scope == scope) uses.update(m.category, (v) => v + 1, ifAbsent: () => 1);
  }
  final base = categoriesOf(kind).keys.toList();
  // En la panadería, primero lo de la panadería.
  if (kind == MoneyKind.gasto && scope == MoneyScope.panaderia) {
    const first = ['Transporte', 'Servicios', 'Equipo', suppliesCategory, 'Publicidad'];
    base
      ..removeWhere(first.contains)
      ..insertAll(0, first);
  }
  final all = [
    ...base,
    for (final c in uses.keys)
      if (!base.contains(c)) c,
  ];
  final order = {for (final (i, c) in all.indexed) c: i};
  // "Otros" siempre al final.
  return all..sort((a, b) {
    if ((a == otherCategory) != (b == otherCategory)) return a == otherCategory ? 1 : -1;
    final c = (uses[b] ?? 0).compareTo(uses[a] ?? 0);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
}

// ---------- La cuenta ----------

enum MoneySource { anotado, compra, pedidos, mercadito }

/// Un renglón de la lista: algo anotado, una compra de insumos o el pan cobrado ese día.
class MoneyRow {
  final MoneySource source;
  final MoneyKind kind;
  final MoneyScope scope;
  final String date;
  final int at;
  final double amount;
  final String title;
  final String category;
  final Movement? movement;
  final Purchase? purchase;

  /// Pedidos o ventas que junta el renglón.
  final int count;

  const MoneyRow({
    required this.source,
    required this.kind,
    required this.scope,
    required this.date,
    this.at = 0,
    required this.amount,
    required this.title,
    required this.category,
    this.movement,
    this.purchase,
    this.count = 0,
  });

  double get signed => kind == MoneyKind.ingreso ? amount : -amount;
}

/// Lo que ya se cobró de un pedido entregado (igual que "cobrado" en Ventas): todo,
/// o solo lo que cubrió su saldo a favor si falta que pague.
double collectedOf(BakeryOrder o) {
  if (o.status != OrderStatus.entregado) return 0;
  final paid = o.paymentMethod == PaymentMethod.efectivo ? o.cashCollected : o.paymentVerified;
  return paid ? o.total : o.total - o.toPay;
}

/// Todo lo que entró y salió en un periodo.
class MoneyStats {
  final SalesPeriod period;

  /// Null = todo junto.
  final MoneyScope? scope;

  /// Del más nuevo al más viejo.
  final List<MoneyRow> rows;

  /// Pan entregado que falta cobrar (no cuenta como dinero que entró).
  final double unpaid;
  final int unpaidCount;

  const MoneyStats({
    required this.period,
    this.scope,
    this.rows = const [],
    this.unpaid = 0,
    this.unpaidCount = 0,
  });

  double _sum(MoneyKind k, [MoneyScope? s]) =>
      _cents(rows.where((r) => r.kind == k && (s == null || r.scope == s)).fold(0, (a, r) => a + r.amount));

  double get income => _sum(MoneyKind.ingreso);
  double get expense => _sum(MoneyKind.gasto);

  /// Lo que quedó (negativo si salió más de lo que entró).
  double get net => _cents(income - expense);

  double netOf(MoneyScope s) => _cents(_sum(MoneyKind.ingreso, s) - _sum(MoneyKind.gasto, s));

  /// Total por categoría, de la más grande a la más chica.
  List<({String category, double total, int count})> byCategory(MoneyKind kind) {
    final total = <String, double>{}, count = <String, int>{};
    for (final r in rows) {
      if (r.kind != kind) continue;
      total.update(r.category, (v) => v + r.amount, ifAbsent: () => r.amount);
      count.update(r.category, (v) => v + 1, ifAbsent: () => 1);
    }
    return [for (final e in total.entries) (category: e.key, total: _cents(e.value), count: count[e.key]!)]
      ..sort((a, b) => b.total.compareTo(a.total));
  }

  /// Los renglones por día, el más nuevo primero.
  List<({String date, List<MoneyRow> rows, double net})> get days {
    final by = <String, List<MoneyRow>>{};
    for (final r in rows) {
      by.putIfAbsent(r.date, () => []).add(r);
    }
    return [
      for (final e in by.entries)
        (date: e.key, rows: e.value, net: _cents(e.value.fold(0, (s, r) => s + r.signed))),
    ];
  }

  factory MoneyStats.compute({
    required SalesPeriod period,
    MoneyScope? scope,
    Iterable<Movement> movements = const [],
    SupplyBook? book,
    Iterable<BakeryOrder> orders = const [],
    Iterable<MarketSale> sales = const [],
  }) {
    final rows = <MoneyRow>[];
    for (final m in movements) {
      if (m.amount <= 0 || m.date.isEmpty || !period.contains(m.date)) continue;
      rows.add(
        MoneyRow(
          source: MoneySource.anotado,
          kind: m.kind,
          scope: m.scope,
          date: dayDateOf(m.date),
          at: m.at,
          amount: m.amount,
          title: m.title,
          category: m.category,
          movement: m,
        ),
      );
    }
    for (final p in book?.purchases ?? const <Purchase>[]) {
      if (p.total <= 0 || p.date.isEmpty || !period.contains(p.date)) continue;
      rows.add(
        MoneyRow(
          source: MoneySource.compra,
          kind: MoneyKind.gasto,
          scope: MoneyScope.panaderia,
          date: dayDateOf(p.date),
          at: p.at,
          amount: p.total,
          title: book?[p.supplyId]?.name ?? p.supplyName,
          category: suppliesCategory,
          purchase: p,
        ),
      );
    }

    // El pan cobrado va en un renglón por día, para no llenar la lista de pedidos.
    var unpaid = 0.0, unpaidCount = 0;
    final money = <String, double>{}, count = <String, int>{};
    for (final o in orders) {
      if (o.status != OrderStatus.entregado || !period.contains(o.deliveryDate)) continue;
      final got = collectedOf(o);
      if (o.total - got > 0.005) {
        unpaid += o.total - got;
        unpaidCount++;
      }
      if (got <= 0) continue;
      final d = dayDateOf(o.deliveryDate);
      money.update(d, (v) => v + got, ifAbsent: () => got);
      count.update(d, (v) => v + 1, ifAbsent: () => 1);
    }
    MoneyRow auto(MoneySource source, String title, String date, double amount, int n) => MoneyRow(
      source: source,
      kind: MoneyKind.ingreso,
      scope: MoneyScope.panaderia,
      date: date,
      amount: _cents(amount),
      title: title,
      category: title,
      count: n,
    );
    for (final e in money.entries) {
      rows.add(auto(MoneySource.pedidos, 'Pan cobrado', e.key, e.value, count[e.key]!));
    }
    final market = <String, double>{}, marketCount = <String, int>{};
    for (final s in sales) {
      if (s.cancelled || s.total <= 0 || !period.contains(s.date)) continue;
      final d = dayDateOf(s.date);
      market.update(d, (v) => v + s.total, ifAbsent: () => s.total);
      marketCount.update(d, (v) => v + 1, ifAbsent: () => 1);
    }
    for (final e in market.entries) {
      rows.add(auto(MoneySource.mercadito, 'Mercadito', e.key, e.value, marketCount[e.key]!));
    }

    rows
      ..removeWhere((r) => scope != null && r.scope != scope)
      ..sort((a, b) {
        final c = b.date.compareTo(a.date);
        return c != 0 ? c : b.at.compareTo(a.at);
      });
    final bakery = scope != MoneyScope.personal;
    return MoneyStats(
      period: period,
      scope: scope,
      rows: rows,
      unpaid: bakery ? _cents(unpaid) : 0,
      unpaidCount: bakery ? unpaidCount : 0,
    );
  }
}
