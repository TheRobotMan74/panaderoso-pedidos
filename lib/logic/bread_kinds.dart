// Qué tipo de pan es, por su nombre. Lo usan la tarjeta de lealtad
// (lib/logic/promos.dart) y el envío (lib/logic/shipping.dart) para lo que
// cuenta "normalmente" cuando el dueño no ha elegido panes en Ajustes.

/// Minúsculas y sin acentos, para comparar nombres.
String plainName(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[áà]'), 'a')
    .replaceAll(RegExp('[éè]'), 'e')
    .replaceAll(RegExp('[íì]'), 'i')
    .replaceAll(RegExp('[óò]'), 'o')
    .replaceAll(RegExp('[úùü]'), 'u');

/// Chocolatín o croissant (jamón y queso, pizza, cuernito…): los panes "de peso".
/// Las donas, mantecadas y demás panes ligeros no.
/// En el servidor es la misma expresión: /chocolat|croissant|cuernito/.
bool isChocolatinOrCroissant(String name) {
  final n = plainName(name);
  return n.contains('chocolat') || n.contains('croissant') || n.contains('cuernito');
}

/// "A", "A y B", "A, B y C" (o con [last] = 'o').
String joinNames(List<String> names, {String last = 'y'}) => switch (names.length) {
      0 => '',
      1 => names.first,
      _ => '${names.sublist(0, names.length - 1).join(', ')} $last ${names.last}',
    };
