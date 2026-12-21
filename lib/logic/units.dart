/// Unidades de los insumos y las recetas.
///
/// El inventario guarda todo en la unidad chica de cada insumo (g, ml o pza),
/// para sumar y restar sin convertir; en la pantalla se escribe en la que sea.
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

  /// La unidad grande de la familia (kg, L o pza).
  CostUnit get big => sameFamily.last;
}

CostUnit costUnitFrom(Object? v) =>
    CostUnit.values.firstWhere((u) => u.name == v, orElse: () => CostUnit.pza);

/// Un número sin ceros de más y con comas: 1250.5 → "1,250.5", 3 → "3".
String plainNumber(num v, {int decimals = 2}) {
  var s = v.abs().toStringAsFixed(decimals);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  final dot = s.indexOf('.');
  final whole = dot < 0 ? s : s.substring(0, dot);
  final rest = dot < 0 ? '' : s.substring(dot);
  final commas = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${v < 0 && s != '0' ? '-' : ''}$commas$rest';
}

/// Una cantidad en la unidad chica [small], escrita como se lee mejor:
/// 6800 g → "6.8 kg", 350 g → "350 g", 1 pza → "1 pza", 32 pza → "32 pzas".
String qtyLabel(double qty, CostUnit small) {
  final u = small.small;
  if (u == CostUnit.pza) {
    final t = plainNumber(qty, decimals: 1);
    return '$t ${t == '1' ? 'pza' : 'pzas'}';
  }
  if (qty.abs() >= 1000) {
    final big = qty / 1000;
    return '${plainNumber(big, decimals: big.abs() >= 10 ? 1 : 2)} ${u.big.label}';
  }
  return '${plainNumber(qty, decimals: qty.abs() < 10 ? 1 : 0)} ${u.label}';
}
