import 'package:material_ui/material_ui.dart';

import '../../logic/shipping.dart';
import '../theme.dart';
import '../widgets.dart';

/// Aviso en "Tu pedido" cuando la dirección queda muy lejos, o cuando lejos el
/// pedido necesita más piezas (Ajustes → Envío). Se ve antes de pedir, con lo que
/// puede hacer: agregar pan, cambiar de dirección, un día de punto fijo o WhatsApp.
class DeliveryLimitNotice extends StatelessWidget {
  final DeliveryLimit limit;

  /// Hay días de punto fijo abiertos (ahí no importa la distancia).
  final bool pickupDays;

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
                  'así nos alcanza para la gasolina ⛽'
              : 'Tu dirección queda a ≈ ${kmLabel(l.km)}. Desde ${kmLabel(l.fromKm)} el pedido mínimo '
                  'es de ${l.minPieces} piezas, así nos alcanza para la gasolina ⛽',
        ),
      TooFar() => (
          '🗺️',
          'Tu dirección queda fuera de nuestra zona de reparto',
          'Queda a ≈ ${kmLabel(l.km)} y por ahora llevamos a domicilio hasta ${kmLabel(l.maxKm)}.',
        ),
    };
    final buttons = [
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
                if (pickupDays) ...[
                  const SizedBox(height: 4),
                  Text(
                    l is TooFew
                        ? 'O elige un día de punto fijo 📍: ahí no hay mínimo.'
                        : 'Puedes elegir un día de punto fijo 📍 y recogerlo ahí.',
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao),
                  ),
                ],
                if (l is TooFar && onWhatsApp != null && !pickupDays) ...[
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

/// Lo que dice la barra del carrito en el menú (en vez de "Elige día y horario")
/// cuando a su dirección principal le aplica una regla. Null = nada especial.
String? cartBarNote(DeliveryLimit? limit) => switch (limit) {
      TooFew(:final minPieces) => 'A tu casa: mínimo $minPieces piezas',
      TooFar() => 'Tu casa queda fuera de la zona de reparto',
      null => null,
    };
