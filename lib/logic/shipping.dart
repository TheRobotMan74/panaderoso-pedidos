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

  const ShippingRules({
    this.enabled = false,
    this.pricePerKm = 2.8,
    this.tiers = defaultTiers,
    this.roundTo = 5,
    this.roadFactor = 1.3,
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
      );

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
    );
  }
}
