import 'package:material_ui/material_ui.dart';

import '../../logic/shipping.dart';
import '../../models.dart' show PickupPoint;
import '../format.dart' show money;
import '../theme.dart';
import '../widgets.dart';

/// Aviso en "Tu pedido" cuando la dirección queda muy lejos, o cuando lejos el
/// pedido necesita más piezas (Ajustes → Envío). Se ve antes de pedir, con lo que
/// puede hacer: agregar pan, cambiar de dirección, un día de punto fijo o WhatsApp.
class DeliveryLimitNotice extends StatelessWidget {
  final DeliveryLimit limit;

  /// Hay días de punto fijo abiertos (ahí no importa la distancia).
  final bool pickupDays;

  /// Lugares de entrega especial que puede elegir cualquier día (Acuity…): ahí
  /// tampoco importa la distancia. Cada uno sale como botón si hay [onPickPoint].
  final List<PickupPoint> points;
  final ValueChanged<PickupPoint>? onPickPoint;

  /// Regresa al menú para agregar pan. Null = sin ese botón.
  final VoidCallback? onAddMore;

  /// Abre WhatsApp con un mensaje ya escrito. Null = sin ese botón.
  final VoidCallback? onWhatsApp;

  /// Elegir otra de sus direcciones. Null = sin ese botón.
  final VoidCallback? onChangeAddress;

  const DeliveryLimitNotice({
    super.key,
    required this.limit,
    this.pickupDays = false,
    this.points = const [],
    this.onPickPoint,
    this.onAddMore,
    this.onWhatsApp,
    this.onChangeAddress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = limit;
    final (emoji, title, body) = switch (l) {
      TooFew() => (
          '🚗',
          'Te falta${l.missing == 1 ? '' : 'n'} ${l.missing} pieza${l.missing == 1 ? '' : 's'} '
              'para llevarlo a tu casa',
          l.fromKm <= 0
              ? 'El pedido mínimo a domicilio es de ${l.minPieces} piezas, '
                  'así nos alcanza para la gasolina ⛽${_notCountedNote(l)}'
              : 'Tu dirección queda a ≈ ${kmLabel(l.km)}. Desde ${kmLabel(l.fromKm)} el pedido mínimo '
                  'es de ${l.minPieces} piezas, así nos alcanza para la gasolina ⛽${_notCountedNote(l)}',
        ),
      TooFar() => (
          '🗺️',
          'Tu dirección queda fuera de nuestra zona de reparto',
          'Queda a ≈ ${kmLabel(l.km)} y por ahora llevamos a domicilio hasta ${kmLabel(l.maxKm)}.',
        ),
    };
    final names = points.map((p) => p.name).join(' o ');
    final buttons = [
      if (onPickPoint != null)
        for (final p in points)
          FilledButton.tonalIcon(
            onPressed: () => onPickPoint!(p),
            icon: const Icon(Icons.location_on_rounded),
            label: Text('Entrega en ${p.name}'),
          ),
      if (l is TooFew && onAddMore != null)
        FilledButton.tonalIcon(
          onPressed: onAddMore,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Agregar más pan'),
        ),
      if (l is TooFar && onChangeAddress != null)
        OutlinedButton.icon(
          onPressed: onChangeAddress,
          icon: const Icon(Icons.place_rounded),
          label: const Text('Otra dirección'),
        ),
      if (l is TooFar && onWhatsApp != null)
        FilledButton.tonalIcon(
          onPressed: onWhatsApp,
          icon: const Icon(Icons.chat_rounded),
          label: const Text('Escríbenos'),
        ),
    ];
    return PanCard(
      margin: EdgeInsets.zero,
      color: const Color(0xFFFBE3DA),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 26, height: 1.1)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall!.copyWith(color: const Color(0xFF8A2F1F))),
                const SizedBox(height: 2),
                Text(body, style: theme.textTheme.bodySmall),
                if (points.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    l is TooFew
                        ? 'O pide con entrega especial en $names 📍: ahí no hay mínimo.'
                        : 'Puedes pedir con entrega especial en $names 📍 y recogerlo ahí.',
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao),
                  ),
                ] else if (pickupDays) ...[
                  const SizedBox(height: 4),
                  Text(
                    l is TooFew
                        ? 'O elige un día de punto fijo 📍: ahí no hay mínimo.'
                        : 'Puedes elegir un día de punto fijo 📍 y recogerlo ahí.',
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao),
                  ),
                ],
                if (l is TooFar && onWhatsApp != null && !pickupDays && points.isEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Escríbenos y vemos cómo le hacemos 🐻',
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao),
                  ),
                ],
                if (buttons.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 6, children: buttons),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _notCountedNote(TooFew l) =>
    l.notCounted.isEmpty ? '' : '. ${notCountedPhrase(l.notCounted)} para el mínimo (llevas ${l.pieces} que sí).';

/// Por qué paga envío, debajo de "Envío $X" en Tu pedido: el cobro extra por
/// vivir lejos, los panes que no cuentan (donas…) y cuánto le falta para que baje.
class ShippingWhy extends StatelessWidget {
  final ShippingQuote quote;
  final ShippingRules rules;

  /// Panes de su pedido que no cuentan ("Donas") y cuántas piezas son.
  final List<String> notCounted;
  final int notCountedPieces;

  /// "chocolatín y croissants".
  final String countedWhat;

  /// " de chocolatín o croissant", o vacío si todos los panes cuentan.
  final String ofWhat;

  /// Piezas (de las que cuentan) que le faltan para el envío gratis. 0 o menos = nada.
  final int missingForFree;

  const ShippingWhy({
    super.key,
    required this.quote,
    required this.rules,
    this.notCounted = const [],
    this.notCountedPieces = 0,
    this.countedWhat = 'chocolatín y croissants',
    this.ofWhat = '',
    this.missingForFree = 0,
  });

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    final q = quote;
    String piezas(int n) => '$n pieza${n == 1 ? '' : 's'}';
    final bigMissing = rules.farBigPieces - q.pieces;
    // Las donas solo se explican si con ellas le saldría más barato: si cerca
    // paga algo, o si lejos ya le alcanzaría para el descuento de pedido grande.
    final donasMatter = notCounted.isNotEmpty &&
        (q.normal > 0 ||
            (q.far > 0 && !q.bigOrder && rules.farBigPieces > 0 && bigMissing <= notCountedPieces));
    final lines = <(String, String, Color)>[
      if (q.far > 0)
        (
          '🚗',
          'Vives a ≈ ${kmLabel(q.km)}. Desde ${kmLabel(rules.farFromKm!)} se cobran '
              '${money(rules.farPerKm)} por cada km de más, por la gasolina de ida y vuelta y el tiempo: '
              '${kmLabel(q.extraKm)} × ${money(rules.farPerKm)} = ${money((q.extraKm * rules.farPerKm).round())}.',
          Pan.cacao,
        ),
      if (q.far > 0 && q.bigOrder)
        ('🎉', 'Por ser pedido grande, el cobro por distancia ${farBigLabel(rules.farBigShare)}.', Pan.salvia),
      // Una pista a la vez: primero lo que le falta para quitar lo normal.
      if (q.far > 0 && !q.bigOrder && rules.farBigPieces > 0 && bigMissing > 0 &&
          !(q.normal > 0 && missingForFree > 0))
        (
          '💡',
          'Con ${piezas(bigMissing)} más$ofWhat, el cobro por distancia ${farBigLabel(rules.farBigShare)}.',
          Pan.caramelo,
        ),
      if (donasMatter)
        ('🍩', '${notCountedPhrase(notCounted)} para el envío, solo $countedWhat (llevas ${q.pieces}).', Pan.cacao),
      if (q.normal > 0 && missingForFree > 0)
        (
          '🎉',
          q.far > 0
              ? 'Con ${piezas(missingForFree)} más$ofWhat, solo pagas lo de la distancia.'
              : 'Con ${piezas(missingForFree)} más$ofWhat, el envío es gratis.',
          Pan.caramelo,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (emoji, text, color) in lines)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 22, child: Text(emoji, style: style)),
                  Expanded(child: Text(text, style: style?.copyWith(color: color))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "baja a la mitad", "baja al 25%", "ya no se cobra".
String farBigLabel(double share) {
  if (share <= 0) return 'ya no se cobra';
  if ((share - 0.5).abs() < 0.001) return 'baja a la mitad';
  return 'baja al ${(share * 100).round()}%';
}

/// Lo que dice la barra del carrito en el menú (en vez de "Elige día y horario")
/// cuando a su dirección principal le aplica una regla. Null = nada especial.
/// Si no hay regla pero vive lejos y paga cobro por distancia, se lo dice con
/// el envío que lleva ([farFee], 0 = nada).
String? cartBarNote(DeliveryLimit? limit, {int farFee = 0, double? km}) => switch (limit) {
      TooFew(:final minPieces) => 'A tu casa: mínimo $minPieces piezas',
      TooFar() => 'Tu casa queda fuera de la zona de reparto',
      null => farFee > 0 && km != null ? 'Vives a ≈ ${kmLabel(km)}: envío ${money(farFee)}' : null,
    };
