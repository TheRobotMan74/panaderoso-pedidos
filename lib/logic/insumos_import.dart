import 'dart:convert';

import '../models.dart';
import 'costs.dart';
import 'insumos.dart';
import 'schedule.dart';

/// Traer los datos de la hoja de cálculo del dueño: insumos, compras y recetas.
///
/// Los datos llegan como un texto (JSON) que el dueño pega en la app: así sus
/// precios y recetas van directo a su base de datos y nunca pasan por el código,
/// que es público.
///
/// ```
/// { "panaderoso": "insumos-1",
///   "insumos": [{nombre, categoria, unidad, presentacion, contenido, precio, minimo?}],
///   "compras": [{insumo, fecha: 'AAAA-MM-DD', cantidad, contenido, total, tienda?, nota?}],
///   "recetas": [{nombre, piezas, otros?, insumos: [{insumo, usa, unidad}]}] }
/// ```
/// Los insumos se reconocen por su nombre, así que pegarlo dos veces no duplica nada.

/// Una receta de la hoja, todavía sin saber de qué pan de la app es.
class ImportedRecipe {
  final String name;
  final Recipe recipe;
  const ImportedRecipe(this.name, this.recipe);
}

class SupplyImport {
  final List<Supply> supplies;
  final List<Purchase> purchases;
  final List<ImportedRecipe> recipes;

  const SupplyImport({this.supplies = const [], this.purchases = const [], this.recipes = const []});

  bool get isEmpty => supplies.isEmpty && purchases.isEmpty && recipes.isEmpty;

  /// Lee el texto pegado. Lanza [FormatException] con un mensaje para el dueño.
  factory SupplyImport.parse(String text) {
    // Al copiar se puede colar algo antes o después: solo cuenta lo que va entre llaves.
    final a = text.indexOf('{'), b = text.lastIndexOf('}');
    Object? data;
    try {
      data = a < 0 || b <= a ? null : jsonDecode(text.substring(a, b + 1));
    } on FormatException {
      throw const FormatException(
        'El texto está incompleto. Cópialo todo, desde el principio hasta el final.',
      );
    }
    if (data is! Map || data['panaderoso'] != 'insumos-1') {
      throw const FormatException(
        'Ese texto no es el de tus insumos. Copia completo el archivo que te mandé.',
      );
    }

    double number(Object? v) => v is num ? v.toDouble() : 0;
    String word(Object? v) => v is String ? v.trim() : '';
    Iterable<Map<Object?, Object?>> rows(Object? v) => v is List ? v.whereType<Map>() : const [];

    final supplies = <String, Supply>{};
    for (final m in rows(data['insumos'])) {
      final name = word(m['nombre']);
      final id = slugOf(name);
      final content = number(m['contenido']);
      if (id.isEmpty || content <= 0) continue;
      final price = number(m['precio']);
      supplies[id] = Supply(
        id: id,
        name: name,
        category: word(m['categoria']),
        unit: costUnitFrom(m['unidad']).small,
        packName: word(m['presentacion']),
        packSize: content,
        prices: [if (price > 0) ManualPrice(price: price, content: content)],
        minimum: number(m['minimo']),
      );
    }

    final purchases = <Purchase>[];
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    final perDay = <String, int>{};
    for (final m in rows(data['compras'])) {
      final id = slugOf(word(m['insumo']));
      final d = word(m['fecha']);
      final s = supplies[id];
      if (s == null || !date.hasMatch(d)) continue;
      // Siempre el mismo id y la misma hora: pegarlo otra vez no duplica compras.
      final n = perDay.update('$d-$id', (v) => v + 1, ifAbsent: () => 1);
      purchases.add(
        Purchase(
          id: 'hoja-$d-$id-$n',
          supplyId: id,
          supplyName: s.name,
          date: d,
          at: parseDateKey(d).millisecondsSinceEpoch + n,
          packs: number(m['cantidad']),
          packSize: number(m['contenido']),
          total: number(m['total']),
          store: word(m['tienda']),
          note: word(m['nota']),
        ),
      );
    }

    final book = SupplyBook(supplies: supplies.values, purchases: purchases);
    final recipes = <ImportedRecipe>[];
    for (final m in rows(data['recetas'])) {
      final name = word(m['nombre']);
      final pieces = number(m['piezas']).toInt();
      if (name.isEmpty || pieces <= 0) continue;
      final ingredients = <Ingredient>[];
      for (final i in rows(m['insumos'])) {
        final who = word(i['insumo']);
        final s = supplies[slugOf(who)];
        if (s == null) {
          throw FormatException('La receta de $name usa "$who", que no viene en la lista de insumos.');
        }
        ingredients.add(
          Ingredient.of(s, useQty: number(i['usa']), useUnit: costUnitFrom(i['unidad']), book: book),
        );
      }
      recipes.add(
        ImportedRecipe(name, Recipe(pieces: pieces, ingredients: ingredients, extra: number(m['otros']))),
      );
    }
    return SupplyImport(supplies: supplies.values.toList(), purchases: purchases, recipes: recipes);
  }

  /// El catálogo como queda: lo que ya estaba en la app no se toca, lo nuevo se agrega.
  SupplyBook mergedWith(SupplyBook book) => SupplyBook(
    supplies: [
      ...book.supplies.values,
      for (final s in supplies)
        if (book[s.id] == null) s,
    ],
    purchases: [...book.purchases, for (final p in newPurchases(book)) p],
  );

  List<Supply> newSupplies(SupplyBook book) => [
    for (final s in supplies)
      if (book[s.id] == null) s,
  ];

  List<Purchase> newPurchases(SupplyBook book) {
    final have = {for (final p in book.purchases) p.id};
    return [
      for (final p in purchases)
        if (!have.contains(p.id)) p,
    ];
  }
}

Set<String> _words(String name) => {
  for (final w in plainText(name).split(RegExp('[^a-z0-9]+')))
    // Sin plural y sin palabritas: "Donas" = "dona", "Croissant de pizza" = "Croissant Pizza".
    if (w.length > 2 && !const {'con', 'del', 'las', 'los'}.contains(w))
      w.endsWith('s') && w.length > 4 ? w.substring(0, w.length - 1) : w,
};

/// El pan de la app que más se parece al nombre de una receta de la hoja, o null.
/// [taken] son los que ya se llevó otra receta.
String? guessProduct(String recipeName, Iterable<Product> products, {Set<String> taken = const {}}) {
  final a = _words(recipeName);
  String? best;
  var bestScore = 0.0;
  for (final p in products) {
    if (taken.contains(p.id)) continue;
    final b = _words(p.name);
    if (a.isEmpty || b.isEmpty) continue;
    final both = a.intersection(b).length;
    // Todas las palabras de uno tienen que estar en el otro.
    if (both < (a.length < b.length ? a.length : b.length)) continue;
    final score = both / a.union(b).length;
    if (score > bestScore) {
      bestScore = score;
      best = p.id;
    }
  }
  return best;
}

/// El costo con receta que se guarda para [id]. Si ese pan ya tenía un costo, el
/// nuevo cuenta desde [today] y lo ya vendido se queda con el de antes.
ItemCost importedCost(
  ImportedRecipe r, {
  required String id,
  required String name,
  required SupplyBook book,
  ItemCost? current,
  required String today,
}) => (current ?? ItemCost(id: id, name: name)).withCost(
  r.recipe.perPieceOn(book) ?? 0,
  today: today,
  name: name,
  recipe: r.recipe,
  follow: true,
);
