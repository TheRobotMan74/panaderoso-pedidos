import 'dart:math' as math;

import 'geo.dart';

/// Cálculo del costo de envío.
///
/// envío = km de ida × precio por km × porcentaje que paga el cliente,
/// redondeado hacia arriba a múltiplos de [roundTo].
/// El porcentaje depende de cuántas piezas lleva el pedido.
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

  /// Piezas mínimas (las que se pagan) cuando la casa está a [minPiecesFromKm] o más.
  /// 0 o 1 = sin mínimo.
  final int minPieces;

  const ShippingRules({
    this.enabled = false,
    this.pricePerKm = 2.8,
    this.tiers = defaultTiers,
    this.roundTo = 5,
    this.roadFactor = 1.3,
    this.maxKm,
    this.minPiecesFromKm,
    this.minPieces = 0,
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

  /// Costo de envío en pesos enteros (con el mismo tope que el servidor).
  int feeFor({required double km, required int pieces}) {
    if (!enabled || km <= 0 || pieces <= 0) return 0;
    final raw = km * pricePerKm * shareFor(pieces);
    if (raw <= 0) return 0;
    final step = roundTo <= 0 ? 1 : roundTo;
    // Restar un poquito evita que 10.0000001 se vuelva 15.
    return math.min(maxFee, ((raw - 1e-9) / step).ceil() * step);
  }

  /// Tope del envío (el servidor tampoco cobra más).
  static const maxFee = 10000;

  /// Porcentaje que paga un pedido chico (de 2 piezas hasta antes del envío gratis).
  /// 0.25 = 25 %.
  double get smallOrderShare => shareFor(2);

  /// Reglas de siempre (1 pieza paga completo, luego [smallShare] y gratis desde
  /// [freeFrom] piezas; null = nunca es gratis), que es lo que se edita en Ajustes.
  ShippingRules withSimpleTiers({required double smallShare, int? freeFrom}) {
    final share = smallShare.clamp(0.0, 1.0).toDouble();
    final free = freeFrom == null ? null : math.max(2, freeFrom);
    return ShippingRules(
      enabled: enabled,
      pricePerKm: pricePerKm,
      roundTo: roundTo,
      roadFactor: roadFactor,
      maxKm: maxKm,
      minPiecesFromKm: minPiecesFromKm,
      minPieces: minPieces,
      tiers: [
        const ShippingTier(1, 1.0),
        if (free != 2) ShippingTier(2, share),
        if (free != null) ShippingTier(free, 0.0),
      ],
    );
  }

  /// Copia cambiando lo que se edita en Ajustes.
  ShippingRules copyWith({bool? enabled, double? pricePerKm}) => ShippingRules(
        enabled: enabled ?? this.enabled,
        pricePerKm: pricePerKm ?? this.pricePerKm,
        tiers: tiers,
        roundTo: roundTo,
        roadFactor: roadFactor,
        maxKm: maxKm,
        minPiecesFromKm: minPiecesFromKm,
        minPieces: minPieces,
      );

  /// Copia con otra zona de reparto (lo de "Hasta dónde llevas" en Ajustes).
  /// null quita el límite; un mínimo de 0 o 1 pieza = sin mínimo.
  ShippingRules withLimits({double? maxKm, double? minPiecesFromKm, int minPieces = 0}) {
    final pieces = math.max(0, minPieces);
    final hasMin = minPiecesFromKm != null && pieces > 1;
    return ShippingRules(
      enabled: enabled,
      pricePerKm: pricePerKm,
      tiers: tiers,
      roundTo: roundTo,
      roadFactor: roadFactor,
      maxKm: maxKm == null || maxKm <= 0 ? null : maxKm,
      minPiecesFromKm: hasMin ? math.max(0.0, minPiecesFromKm) : null,
      minPieces: hasMin ? pieces : 0,
    );
  }

  /// ¿Hay alguna regla de distancia (máximo de km o pedido mínimo)?
  bool get hasLimits => maxKm != null || (minPiecesFromKm != null && minPieces > 1);

  /// Si un pedido a domicilio de [pieces] piezas a [km] (de camino) no se puede
  /// hacer, por qué. null = sí se puede. El servidor (hacerPedido y cambiarDireccion)
  /// hace la misma revisión con limiteEnvio.
  DeliveryLimit? limitFor({required double km, required int pieces}) {
    final max = maxKm;
    if (max != null && km > max + 1e-9) return TooFar(km: km, maxKm: max);
    final from = minPiecesFromKm;
    if (from != null && minPieces > 1 && km >= from - 1e-9 && pieces < minPieces) {
      return TooFew(km: km, fromKm: from, minPieces: minPieces, pieces: pieces);
    }
    return null;
  }

  /// Como [limitFor], desde el punto de salida a la casa. null si falta alguno de
  /// los dos puntos en el mapa (no se puede medir, así que no se detiene el pedido).
  DeliveryLimit? limitForTrip({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
    required int pieces,
  }) {
    final km = tripKm(baseLat: baseLat, baseLng: baseLng, homeLat: homeLat, homeLng: homeLng);
    return km == null ? null : limitFor(km: km, pieces: pieces);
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

  /// Envío de un pedido de [pieces] piezas desde el punto de salida a la casa.
  /// 0 si está apagado o falta el punto de salida o la casa en el mapa.
  /// El servidor (función hacerPedido) hace exactamente la misma cuenta.
  int feeForTrip({
    required double? baseLat,
    required double? baseLng,
    required double? homeLat,
    required double? homeLng,
    required int pieces,
  }) {
    final km = tripKm(baseLat: baseLat, baseLng: baseLng, homeLat: homeLat, homeLng: homeLng);
    return km == null ? 0 : feeFor(km: km, pieces: pieces);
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
    );
  }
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
  final int pieces;
  const TooFew({required super.km, required this.fromKm, required this.minPieces, required this.pieces});

  /// Cuántas piezas le faltan.
  int get missing => minPieces - pieces;

  @override
  String get message => fromKm <= 0
      ? 'El pedido mínimo a domicilio es de $minPieces piezas. '
          'Te falta${missing == 1 ? '' : 'n'} $missing.'
      : 'Tu dirección queda a ≈ ${kmLabel(km)}. Desde ${kmLabel(fromKm)}, el pedido mínimo '
          'es de $minPieces piezas. Te falta${missing == 1 ? '' : 'n'} $missing.';
}

/// "12 km", "12.5 km" (un decimal solo si hace falta).
String kmLabel(double km) {
  final r = (km * 10).round() / 10;
  return r == r.roundToDouble() ? '${r.toInt()} km' : '${r.toStringAsFixed(1)} km';
}
