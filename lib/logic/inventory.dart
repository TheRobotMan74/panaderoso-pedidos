import 'dart:math' as math;

import '../models.dart';
import 'costs.dart';
import 'insumos.dart';
import 'schedule.dart';

/// El inventario: cuánto queda de cada insumo ahorita.
///
/// queda = último conteo + compras de después − lo que gastó el pan que salió
///
/// Cada pan baja sus insumos **una sola vez**, cuando sale: al marcar el pedido
/// como entregado o al venderlo (o regalarlo) en la caja del mercadito. La app no
/// lleva un registro de lo que horneas, así que hornear no baja nada; el pan que
/// se horneó y no se vendió se anota aparte ([Waste]). Un pedido cancelado, movido
/// o corregido se arregla solo, porque todo se vuelve a sumar cada vez.
///
/// Se hornea un día antes de entregar: por eso el conteo dice hasta qué día ya
/// estaba horneado ([StockCount.bakedThrough]) y solo se resta el pan de después.

/// Cómo está un insumo.
enum SupplyStatus { sinContar, seAcabo, noAlcanza, poco, bien }

/// Lo que queda de un insumo y de dónde sale la cuenta.
class SupplyStock {
  final Supply supply;

  /// Lo contado, lo comprado después y lo que se gastó después (unidad chica).
  final double counted;
  final double bought;
  final double used;

  /// Lo que ocupan los pedidos que faltan entregar y lo que queda en el mercadito abierto.
  final double pending;

  /// Lo gastado por pan: id del pan → cantidad de este insumo.
  final Map<String, double> usedBy;

  const SupplyStock({
    required this.supply,
    this.counted = 0,
    this.bought = 0,
    this.used = 0,
    this.pending = 0,
    this.usedBy = const {},
  });

  bool get isCounted => supply.count != null;

  /// Lo que queda según las cuentas. Puede salir negativo si se usó más de lo que
  /// dice la receta o faltó anotar una compra. Null = nunca se ha contado.
  double? get left => isCounted ? counted + bought - used : null;

  /// Lo que se enseña: nunca menos de cero.
  double get shown => math.max(0, left ?? 0);

  /// Lo que falta para los pedidos pendientes (0 = alcanza).
  double get short => isCounted ? math.max(0, pending - shown) : 0;

  SupplyStatus get status {
    final l = left;
    if (l == null) return SupplyStatus.sinContar;
    // Media unidad de margen: las recetas dan decimales.
    if (l < 0.5 && (used > 0 || pending > 0 || counted > 0)) return SupplyStatus.seAcabo;
    if (short >= 0.5) return SupplyStatus.noAlcanza;
    if (supply.minimum > 0 && l < supply.minimum) return SupplyStatus.poco;
    return SupplyStatus.bien;
  }

  /// Hay que comprar.
  bool get needsBuying =>
      status == SupplyStatus.seAcabo || status == SupplyStatus.noAlcanza || status == SupplyStatus.poco;
}

/// Todo el inventario.
class Inventory {
  final SupplyBook book;
  final CostBook costs;

  /// En orden alfabético.
  final List<SupplyStock> items;

  /// Panes que salieron (desde el primer conteo) sin receta ligada al catálogo:
  /// no bajaron nada. Nombre → piezas.
  final Map<String, int> withoutRecipe;

  const Inventory({
    required this.book,
    required this.costs,
    this.items = const [],
    this.withoutRecipe = const {},
  });

  SupplyStock? operator [](String id) => items.where((s) => s.supply.id == id).firstOrNull;

  int get countedItems => items.where((s) => s.isCounted).length;

  /// Lo que vale lo que queda, con los precios de hoy.
  double get value => items.fold(0, (s, i) => s + i.shown * (book.priceOf(i.supply.id) ?? 0));

  /// Lo que hay que comprar, primero lo más urgente.
  List<SupplyStock> get toBuy =>
      items.where((s) => s.needsBuying).toList()..sort((a, b) => a.status.index.compareTo(b.status.index));

  /// Para cuántas piezas alcanza una receta y qué insumo se acaba primero.
  /// Null si falta contar alguno de sus insumos.
  ({int pieces, Supply limit})? enoughFor(Recipe r) {
    ({int pieces, Supply limit})? out;
    for (final e in r.usePerPiece.entries) {
      final s = this[e.key];
      if (s == null) continue;
      if (!s.isCounted) return null;
      final n = (s.shown / e.value + 1e-6).floor();
      if (out == null || n < out.pieces) out = (pieces: n, limit: s.supply);
    }
    return out;
  }

  /// Desde qué día hay que leer pedidos y ventas para sacar la cuenta.
  static String readFrom(SupplyBook book, DateTime now) {
    var from = dateKey(now);
    for (final s in book.supplies.values) {
      final d = s.count?.bakedThrough;
      if (d != null && d.compareTo(from) < 0) from = d;
    }
    return from;
  }

  factory Inventory.compute({
    required SupplyBook book,
    required CostBook costs,
    Iterable<BakeryOrder> orders = const [],
    Iterable<MarketSale> sales = const [],
    Market? openMarket,
    Iterable<Waste> waste = const [],
    required DateTime now,
  }) {
    final today = dateKey(now);

    // Piezas por pan y por día: lo que ya salió y lo que falta.
    final out = <(String, String), int>{}, pending = <(String, String), int>{};
    final names = <String, String>{};
    void add(Map<(String, String), int> to, String product, String date, int n, String name) {
      if (n <= 0) return;
      if (name.trim().isNotEmpty) names[product] = name.trim();
      to.update((product, dayDateOf(date)), (v) => v + n, ifAbsent: () => n);
    }

    for (final o in orders) {
      if (o.status == OrderStatus.entregado) {
        for (final it in o.items) {
          add(out, it.productId, o.deliveryDate, it.qty, it.name);
        }
      } else if (o.isPending && dayDateOf(o.deliveryDate).compareTo(today) >= 0) {
        for (final it in o.items) {
          add(pending, it.productId, o.deliveryDate, it.qty, it.name);
        }
      }
    }
    final soldInOpen = <String, int>{};
    for (final s in sales) {
      if (s.cancelled) continue;
      for (final it in s.items) {
        add(out, it.productId, s.date, it.qty, it.name);
        if (s.marketId == openMarket?.id) {
          soldInOpen.update(it.productId, (v) => v + it.qty, ifAbsent: () => it.qty);
        }
      }
    }
    if (openMarket != null && openMarket.date.compareTo(today) >= 0) {
      for (final it in openMarket.items) {
        add(pending, it.productId, openMarket.date, it.qty - (soldInOpen[it.productId] ?? 0), it.name);
      }
    }
    for (final w in waste) {
      for (final e in w.pieces.entries) {
        add(out, e.key, w.date, e.value, w.names[e.key] ?? '');
      }
    }

    final perPiece = {for (final i in costs.items.values) i.id: i.recipe?.usePerPiece ?? const {}};
    final firstCount = book.supplies.values
        .map((s) => s.count?.bakedThrough)
        .nonNulls
        .fold<String?>(null, (a, b) => a == null || b.compareTo(a) < 0 ? b : a);
    final withoutRecipe = <String, int>{};
    if (firstCount != null) {
      for (final MapEntry(key: (product, date), value: n) in out.entries) {
        if (date.compareTo(firstCount) <= 0 || (perPiece[product]?.isNotEmpty ?? false)) continue;
        withoutRecipe.update(names[product] ?? 'Pan', (v) => v + n, ifAbsent: () => n);
      }
    }

    // Lo que gasta de cada insumo, con su propio día de conteo.
    final byName = book.byName;
    final items = <SupplyStock>[];
    for (final s in byName) {
      final c = s.count;
      final baked = c?.bakedThrough ?? '';
      var used = 0.0, wait = 0.0, bought = 0.0;
      final usedBy = <String, double>{};
      if (c != null) {
        for (final MapEntry(key: (product, date), value: n) in out.entries) {
          final per = perPiece[product]?[s.id];
          if (per == null || date.compareTo(baked) <= 0) continue;
          used += per * n;
          usedBy.update(product, (v) => v + per * n, ifAbsent: () => per * n);
        }
        for (final p in book.purchasesOf(s.id)) {
          if (_afterCount(p, c)) bought += p.qty;
        }
      }
      for (final MapEntry(key: (product, date), value: n) in pending.entries) {
        final per = perPiece[product]?[s.id];
        if (per == null || date.compareTo(baked) <= 0) continue;
        wait += per * n;
      }
      items.add(
        SupplyStock(
          supply: s,
          counted: c?.qty ?? 0,
          bought: bought,
          used: used,
          pending: wait,
          usedBy: usedBy,
        ),
      );
    }
    return Inventory(book: book, costs: costs, items: items, withoutRecipe: withoutRecipe);
  }

  /// La compra se hizo después de contar (si no, ya estaba en el conteo).
  static bool _afterCount(Purchase p, StockCount c) {
    final d = p.date.compareTo(c.date);
    return d > 0 || (d == 0 && p.at > c.at);
  }
}

/// Lo que sobró de un mercadito ya cerrado: id del pan → piezas.
Map<String, int> marketLeftovers(Market m, Iterable<MarketSale> sales) {
  final sold = <String, int>{};
  for (final s in sales) {
    if (s.cancelled || s.marketId != m.id) continue;
    for (final it in s.items) {
      sold.update(it.productId, (v) => v + it.qty, ifAbsent: () => it.qty);
    }
  }
  return {
    for (final it in m.items)
      if (it.qty - (sold[it.productId] ?? 0) > 0) it.productId: it.qty - (sold[it.productId] ?? 0),
  };
}

/// Días con pan por entregar de mañana en adelante (para preguntar, al contar,
/// hasta cuál ya está horneado). Lo más, tres.
List<String> bakeAheadDays(Iterable<BakeryOrder> orders, DateTime now) {
  final today = dateKey(now);
  final limit = dateKey(DateTime(now.year, now.month, now.day + 3));
  final days = {
    for (final o in orders)
      if (o.isPending) dayDateOf(o.deliveryDate),
  }.where((d) => d.compareTo(today) > 0 && d.compareTo(limit) <= 0).toList()..sort();
  return days;
}
