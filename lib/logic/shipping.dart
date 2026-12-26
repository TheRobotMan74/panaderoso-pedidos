import 'dart:math' as math;

import '../models.dart';
import 'bread_kinds.dart';
import 'geo.dart';

/// Cálculo del costo de envío.
///
/// envío = km de ida × precio por km × porcentaje que paga el cliente,
/// redondeado hacia arriba a múltiplos de [roundTo].
/// El porcentaje depende de cuántas piezas lleva el pedido, y solo cuentan los
/// panes que eligió el dueño (normalmente chocolatín y croissants; las donas y
/// las mantecadas no, porque son ligeras y no sale a cuenta repartirlas).
class ShippingTier {
  /// Desde cuántas piezas aplica este porcentaje.
  final int minPieces;

  /// Fracción del costo que paga el cliente (1.0 = completo, 0 = gratis).
  final double customerShare;

  const ShippingTier(this.minPieces, this.customerShare);

  Map<String, dynamic> toMap() =>
      {'minPieces': minPieces, 'customerShare': customerShare};

  factory ShippingTier.fromMap(Map<String, dynamic> m) => ShippingTier(
        (m['minPieces'] as num).toInt(),
        (m['customerShare'] as num).toDouble(),
      );
}

class ShippingRules {
  /// Si es false, el envío es gratis para todos.
  final bool enabled;

  /// Pesos por kilómetro (gasolina: $25 por litro ÷ 9 km por litro ≈ 2.80).
  final double pricePerKm;

  /// Rangos por piezas, de menor a mayor.
  final List<ShippingTier> tiers;

  /// Redondeo hacia arriba, en pesos.
  final int roundTo;

  /// Las calles no van en línea recta: los km en línea recta se multiplican por esto
  /// para acercarse a lo que de verdad se maneja (1.3 = 30% más).
  final double roadFactor;

  /// Hasta cuántos km (de camino, solo la ida) se lleva a domicilio. null = a cualquier distancia.
  /// Aplica aunque el cobro de envío esté apagado.
  final double? maxKm;

  /// Desde cuántos km (de camino) se pide un mínimo de piezas. null = no hay mínimo.
  /// 0 = el mínimo es para todos los pedidos a domicilio.
  final double? minPiecesFromKm;

  /// Piezas mínimas (de las que cuentan, ver [countProductIds]) cuando la casa
  /// está a [minPiecesFromKm] o más. 0 o 1 = sin mínimo.
  final int minPieces;

  /// Qué panes cuentan como pieza para el envío: el % que paga, el envío gratis
  /// y el pedido mínimo lejos. Vacío = chocolatín y croissants (lo normal).
  /// Así 2 chocolatines + 4 donas cuentan como 2 piezas.
  final List<String> countProductIds;

  /// Cobro extra para los que viven lejos: desde [farFromKm] km (de camino) se
  /// cobran [farPerKm] pesos por cada km de más, aunque el pedido lleve 6 piezas o
  /// más (cubre la gasolina de ida y vuelta de esos km y tu tiempo). Se suma a lo
  /// normal. null o 0 = sin cobro extra.
  final double? farFromKm;
  final double farPerKm;

  /// Pedido grande: desde [farBigPieces] piezas (de las que cuentan) el cobro
  /// extra baja a [farBigShare] (0.5 = la mitad, 0 = no se cobra). 0 = sin descuento.
  final int farBigPieces;
  final double farBigShare;

  const ShippingRules({
    this.enabled = false,
    this.pricePerKm = 2.8,
    this.tiers = defaultTiers,
    this.roundTo = 5,
    this.roadFactor = 1.3,
    this.maxKm,
    this.minPiecesFromKm,
    this.minPieces = 0,
    this.countProductIds = const [],
    this.farFromKm,
    this.farPerKm = 0,
    this.farBigPieces = 0,
    this.farBigShare = 0.5,
  });

  static const defaultTiers = [
    // 1 pieza paga el envío completo; de 2 a 5 solo una parte chica (25%);
    // desde media docena es gratis (ganancia ≈ $25 por pieza → $150 cubren cualquier viaje).
    ShippingTier(1, 1.0),
    ShippingTier(2, 0.25),
    ShippingTier(6, 0.0),
  ];

  /// Fracción que paga el cliente para un pedido con [pieces] piezas.
  double shareFor(int pieces) {
    var share = 1.0;
    final sorted = [...tiers]..sort((a, b) => a.minPieces.compareTo(b.minPieces));
    for (final t in sorted) {
      if (pieces >= t.minPieces) share = t.customerShare;
    }
    return share;
  }

  /// true si este pan cuenta como pieza para el envío (ver [countProductIds]).
  bool countsForShipping({required String productId, required String name}) =>
      countProductIds.isEmpty ? isChocolatinOrCroissant(name) : countProductIds.contains(productId);

  /// Piezas de un pedido (o carrito) que cuentan para el envío. Las regaladas no.
  /// El servidor cuenta igual (piezasEnvio en functions/index.js).
  int countedPieces(Iterable<OrderItem> items) => items
      .where((i) => !i.isGift && i.qty > 0 && countsForShipping(productId: i.productId, name: i.name))
      .fold(0, (s, i) => s + i.qty);

  /// Nombres de los panes de [items] que no cuentan para el envío ("Donas").
  List<String> notCountedNames(Iterable<OrderItem> items) => [
        ...{
          for (final i in items)
            if (!i.isGift && i.qty > 0 && !countsForShipping(productId: i.productId, name: i.name)) i.name,
        },
      ];

  /// Los panes del catálogo que cuentan para el envío.
  List<Product> countedProducts(List<Product> products) =>
      products.where((p) => countsForShipping(productId: p.id, name: p.name)).toList();

  /// ¿Todos los panes del catálogo cuentan? (entonces no hace falta explicar nada).
  bool allCount(List<Product> products) =>
      products.every((p) => countsForShipping(productId: p.id, name: p.name));

  /// Cómo se le dice al cliente qué cuenta: "chocolatín y croissants" (lo normal)
  /// o los nombres que eligió el dueño. Con [or]: "chocolatín o croissant".
  String countedWhat(List<Product> products, {bool or = false}) {
    final names = countProductIds.isEmpty ? const <String>[] : countedProducts(products).map((p) => p.name).toList();
    if (names.isEmpty) return or ? 'chocolatín o croissant' : 'chocolatín y croissants';
    return joinNames(names, last: or ? 'o' : 'y');
  }

  /// ¿Hay cobro extra para los que viven lejos?
  bool get hasFarCharge => farFromKm != null && farPerKm > 0;

  /// Cómo sale el envío a [km] (de camino, la ida) con [pieces] piezas (las que
  /// cuentan, ver [countedPieces]): lo normal + el cobro extra por lejos.
  /// Un pedido de puras donas (0 piezas que cuentan) paga como 1 pieza.
  /// El servidor hace la misma cuenta (costoEnvio en functions/index.js).
  ShippingQuote quoteFor({required double km, required int pieces}) {
    if (!enabled || km <= 0 || pieces < 0) return ShippingQuote.free(km: km, pieces: pieces);
    final normal = km * pricePerKm * shareFor(pieces);
    final from = farFromKm;
    final extraKm = hasFarCharge && km > from! ? km - from : 0.0;
    final big = extraKm > 0 && farBigPieces > 0 && pieces >= farBigPieces;
    final far = extraKm * farPerKm * (big ? farBigShare.clamp(0.0, 1.0) : 1.0);
    final raw = (normal > 0 ? normal : 0.0) + (far > 0 ? far : 0.0);
    final step = roundTo <= 0 ? 1 : roundTo;
    // Restar un poquito evita que 10.0000001 se vuelva 15.
    final fee = raw <= 0 ? 0 : math.min(maxFee, ((raw - 1e-9) / step).ceil() * step);
    return ShippingQuote(
      km: km,
      pieces: pieces,
      fee: fee,
      normal: normal > 0 ? normal : 0,
      far: far > 0 ? far : 0,
      extraKm: extraKm,
      bigOrder: big,
    );
  }

  /// Costo de envío en pesos enteros (con el mismo tope que el servidor).
  /// [pieces] son las que cuentan ([countedPieces]).
  int feeFor({required double km, required int pieces}) => quoteFor(km: km, pieces: pieces).fee;

  /// Tope del envío (el servidor tampoco cobra más).
  static const maxFee = 10000;

  /// Porcentaje que paga un pedido chico (de 2 piezas hasta antes del envío gratis).
  /// 0.25 = 25 %.
  double get smallOrderShare => shareFor(2);

  /// Copia cambiando solo lo que se pasa. Para los que pueden quedar en null
  /// (sin límite) se pasa [_keep] para dejarlos como están.
  ShippingRules _copy({
    bool? enabled,
    double? pricePerKm,
    List<ShippingTier>? tiers,
    Object? maxKm = _keep,
    Object? minPiecesFromKm = _keep,
    int? minPieces,
    List<String>? countProductIds,
    Object? farFromKm = _keep,
    double? farPerKm,
    int? farBigPieces,
    double? farBigShare,
  }) =>
      ShippingRules(
        enabled: enabled ?? this.enabled,
        pricePerKm: pricePerKm ?? this.pricePerKm,
        tiers: tiers ?? this.tiers,
        roundTo: roundTo,
        roadFactor: roadFactor,
        maxKm: identical(maxKm, _keep) ? this.maxKm : maxKm as double?,
        minPiecesFromKm: identical(minPiecesFromKm, _keep) ? this.minPiecesFromKm : minPiecesFromKm as double?,
        minPieces: minPieces ?? this.minPieces,
        countProductIds: countProductIds ?? this.countProductIds,
        farFromKm: identical(farFromKm, _keep) ? this.farFromKm : farFromKm as double?,
        farPerKm: farPerKm ?? this.farPerKm,
        farBigPieces: farBigPieces ?? this.farBigPieces,
        farBigShare: farBigShare ?? this.farBigShare,
      );

  static const _keep = Object();

  /// Reglas de siempre (1 pieza paga completo, luego [smallShare] y gratis desde
  /// [freeFrom] piezas; null = nunca es gratis), que es lo que se edita en Ajustes.
  ShippingRules withSimpleTiers({required double smallShare, int? freeFrom}) {
    final share = smallShare.clamp(0.0, 1.0).toDouble();
    final free = freeFrom == null ? null : math.max(2, freeFrom);
    return _copy(tiers: [
      const ShippingTier(1, 1.0),
      if (free != 2) ShippingTier(2, share),
      if (free != null) ShippingTier(free, 0.0),
    ]);
  }

  /// Copia cambiando lo que se edita en Ajustes.
  ShippingRules copyWith({bool? enabled, double? pricePerKm}) =>
      _copy(enabled: enabled, pricePerKm: pricePerKm);

  /// Copia con otros panes que cuentan para el envío. Vacío = chocolatín y croissants.
  ShippingRules withCountedProducts(Iterable<String> ids) => _copy(countProductIds: [
        for (final id in ids)
          if (id.isNotEmpty) id,
      ]);

  /// Copia con otra zona de reparto (lo de "Hasta dónde llevas" en Ajustes).
  /// null quita el límite; un mínimo de 0 o 1 pieza = sin mínimo.
  ShippingRules withLimits({double? maxKm, double? minPiecesFromKm, int minPieces = 0}) {
    final pieces = math.max(0, minPieces);
    final hasMin = minPiecesFromKm != null && pieces > 1;
    return _copy(
      maxKm: maxKm == null || maxKm <= 0 ? null : maxKm,
      minPiecesFromKm: hasMin ? math.max(0.0, minPiecesFromKm) : null,
      minPieces: hasMin ? pieces : 0,
    );
  }

  /// Copia con otro cobro extra por lejos (Ajustes → Envío → Los que viven lejos).
  /// [fromKm] null o [perKm] 0 = sin cobro extra; [bigPieces] 0 = sin descuento.
  ShippingRules withFarCharge({double? fromKm, double perKm = 0, int bigPieces = 0, double bigShare = 0.5}) {
    final on = fromKm != null && perKm > 0;
    return _copy(
      farFromKm: on ? math.max(0.0, fromKm) : null,
      farPerKm: on ? perKm : 0,
      farBigPieces: on ? math.max(0, bigPieces) : 0,
      farBigShare: bigShare.clamp(0.0, 1.0).toDouble(),
    );
  }

  /// ¿Hay alguna regla de distancia (máximo de km o pedido mínimo)?
  bool get hasLimits => maxKm != null || (minPiecesFromKm != null && minPieces > 1);

  /// A domicilio, ¿falta marcar la casa en el mapa? Hace falta si se cobra envío o hay
  /// zona de reparto. Igual que faltaMapa en functions/index.js.
  bool needsPin({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
  }) =>
      (enabled || hasLimits) &&
      baseLat != null &&
      baseLng != null &&
      (homeLat == null || homeLng == null);

  /// Si un pedido a domicilio de [pieces] piezas (de las que cuentan, ver
  /// [countedPieces]) a [km] (de camino) no se puede hacer, por qué. null = sí se
  /// puede. [notCounted]: los panes del pedido que no cuentan, para decírselo.
  /// El servidor (hacerPedido y cambiarDireccion) hace la misma revisión con limiteEnvio.
  DeliveryLimit? limitFor({required double km, required int pieces, List<String> notCounted = const []}) {
    final max = maxKm;
    if (max != null && km > max + 1e-9) return TooFar(km: km, maxKm: max);
    final from = minPiecesFromKm;
    if (from != null && minPieces > 1 && km >= from - 1e-9 && pieces < minPieces) {
      return TooFew(km: km, fromKm: from, minPieces: minPieces, pieces: pieces, notCounted: notCounted);
    }
    return null;
  }

  /// [limitFor] de un pedido o carrito: cuenta solo las piezas que cuentan.
  DeliveryLimit? limitForItems({required double km, required Iterable<OrderItem> items}) =>
      limitFor(km: km, pieces: countedPieces(items), notCounted: notCountedNames(items));

  /// Como [limitFor], desde el punto de salida a la casa. null si falta alguno de
  /// los dos puntos en el mapa (no se puede medir, así que no se detiene el pedido).
  DeliveryLimit? limitForTrip({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
    required Iterable<OrderItem> items,
  }) {
    final km = tripKm(baseLat: baseLat, baseLng: baseLng, homeLat: homeLat, homeLng: homeLng);
    return km == null ? null : limitForItems(km: km, items: items);
  }

  /// Km de ida (aproximados por calle) del punto de salida a la casa del cliente.
  /// null si falta alguno de los dos puntos.
  double? tripKm({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
  }) {
    if (baseLat == null || baseLng == null || homeLat == null || homeLng == null) return null;
    return kmBetween(baseLat, baseLng, homeLat, homeLng);
  }

  /// Km de ida (aproximados por calle) del punto de salida a la casa del cliente.
  double kmBetween(double fromLat, double fromLng, double toLat, double toLng) =>
      distanceMeters(fromLat, fromLng, toLat, toLng) / 1000 * roadFactor;

  /// Envío de un pedido (o carrito) desde el punto de salida a la casa, contando
  /// solo las piezas que cuentan. 0 si está apagado, si no lleva nada o si falta
  /// el punto de salida o la casa en el mapa.
  /// El servidor (función hacerPedido) hace exactamente la misma cuenta.
  int feeForTrip({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
    required Iterable<OrderItem> items,
  }) {
    if (!items.any((i) => !i.isGift && i.qty > 0)) return 0;
    final km = tripKm(baseLat: baseLat, baseLng: baseLng, homeLat: homeLat, homeLng: homeLng);
    return km == null ? 0 : feeFor(km: km, pieces: countedPieces(items));
  }

  /// Piezas desde las que el envío es gratis, o null si nunca lo es.
  int? freeFromPieces() {
    final free = tiers.where((t) => t.customerShare == 0).toList()
      ..sort((a, b) => a.minPieces.compareTo(b.minPieces));
    return free.isEmpty ? null : free.first.minPieces;
  }

  Map<String, dynamic> toMap() => {
        'enabled': enabled,
        'pricePerKm': pricePerKm,
        'tiers': tiers.map((t) => t.toMap()).toList(),
        'roundTo': roundTo,
        'roadFactor': roadFactor,
        'maxKm': maxKm,
        'minPiecesFromKm': minPiecesFromKm,
        'minPieces': minPieces,
        'countProductIds': countProductIds,
        'farFromKm': farFromKm,
        'farPerKm': farPerKm,
        'farBigPieces': farBigPieces,
        'farBigShare': farBigShare,
      };

  factory ShippingRules.fromMap(Map<String, dynamic>? m) {
    if (m == null) return const ShippingRules();
    final tiers = (m['tiers'] as List?)
        ?.map((e) => ShippingTier.fromMap(Map<String, dynamic>.from(e as Map)))
        .toList();
    return ShippingRules(
      enabled: m['enabled'] as bool? ?? false,
      pricePerKm: (m['pricePerKm'] as num?)?.toDouble() ?? 2.8,
      tiers: (tiers == null || tiers.isEmpty) ? defaultTiers : tiers,
      roundTo: (m['roundTo'] as num?)?.toInt() ?? 5,
      roadFactor: (m['roadFactor'] as num?)?.toDouble() ?? 1.3,
      maxKm: (m['maxKm'] as num?)?.toDouble(),
      minPiecesFromKm: (m['minPiecesFromKm'] as num?)?.toDouble(),
      minPieces: (m['minPieces'] as num?)?.toInt() ?? 0,
      countProductIds: [
        for (final v in (m['countProductIds'] as List?) ?? const [])
          if (v is String && v.isNotEmpty) v,
      ],
      farFromKm: (m['farFromKm'] as num?)?.toDouble(),
      farPerKm: (m['farPerKm'] as num?)?.toDouble() ?? 0,
      farBigPieces: (m['farBigPieces'] as num?)?.toInt() ?? 0,
      farBigShare: (m['farBigShare'] as num?)?.toDouble() ?? 0.5,
    );
  }
}

/// Cómo sale el envío de un pedido, por partes (para explicárselo al cliente).
class ShippingQuote {
  /// Km de camino, solo la ida.
  final double km;

  /// Piezas que cuentan para el envío.
  final int pieces;

  /// Lo que se cobra (redondeado).
  final int fee;

  /// Lo normal (km × precio × % según piezas), sin redondear.
  final double normal;

  /// Cobro extra por vivir lejos, sin redondear.
  final double far;

  /// Km de más (después de donde empieza el cobro extra).
  final double extraKm;

  /// Le tocó el descuento de pedido grande en el cobro extra.
  final bool bigOrder;

  const ShippingQuote({
    required this.km,
    required this.pieces,
    required this.fee,
    this.normal = 0,
    this.far = 0,
    this.extraKm = 0,
    this.bigOrder = false,
  });

  const ShippingQuote.free({required this.km, required this.pieces})
      : fee = 0,
        normal = 0,
        far = 0,
        extraKm = 0,
        bigOrder = false;
}

/// Por qué no se puede llevar un pedido a domicilio (ver [ShippingRules.limitFor]).
sealed class DeliveryLimit {
  /// Km de camino, solo la ida, a la casa del cliente.
  final double km;
  const DeliveryLimit({required this.km});

  /// Lo que se le dice al cliente: el mismo texto que manda el servidor
  /// (limiteEnvio en functions/index.js).
  String get message;
}

/// La casa queda más lejos de lo que se lleva a domicilio.
class TooFar extends DeliveryLimit {
  final double maxKm;
  const TooFar({required super.km, required this.maxKm});

  @override
  String get message => 'Tu dirección queda a ≈ ${kmLabel(km)} y por ahora llevamos a domicilio '
      'hasta ${kmLabel(maxKm)}. Escríbenos por WhatsApp y vemos cómo le hacemos.';
}

/// Lejos, el pedido necesita más piezas.
class TooFew extends DeliveryLimit {
  final double fromKm;
  final int minPieces;

  /// Las que cuentan (ver [ShippingRules.countedPieces]).
  final int pieces;

  /// Panes del pedido que no cuentan para el mínimo ("Donas").
  final List<String> notCounted;

  const TooFew({
    required super.km,
    required this.fromKm,
    required this.minPieces,
    required this.pieces,
    this.notCounted = const [],
  });

  /// Cuántas piezas le faltan.
  int get missing => minPieces - pieces;

  @override
  String get message => (fromKm <= 0
          ? 'El pedido mínimo a domicilio es de $minPieces piezas. '
              'Te falta${missing == 1 ? '' : 'n'} $missing.'
          : 'Tu dirección queda a ≈ ${kmLabel(km)}. Desde ${kmLabel(fromKm)}, el pedido mínimo '
              'es de $minPieces piezas. Te falta${missing == 1 ? '' : 'n'} $missing.') +
      (notCounted.isEmpty ? '' : ' ${notCountedPhrase(notCounted)} para el mínimo.');
}

/// "Donas no cuentan", "Donas y Mantecadas no cuentan", "Cheesecake no cuenta".
/// Igual que en el servidor (noCuentan en functions/index.js).
String notCountedPhrase(List<String> names) => '${joinNames(names)} no '
    '${names.length > 1 || plainName(names.single).trim().endsWith('s') ? 'cuentan' : 'cuenta'}';

/// "12 km", "12.5 km" (un decimal solo si hace falta).
String kmLabel(double km) {
  final r = (km * 10).round() / 10;
  return r == r.roundToDouble() ? '${r.toInt()} km' : '${r.toStringAsFixed(1)} km';
}
