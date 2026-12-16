import 'package:material_ui/material_ui.dart';

import '../logic/schedule.dart';
import '../models.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

/// Aviso claro para el cliente: ese día no es a domicilio, se entrega en un lugar.
class PickupDayNotice extends StatelessWidget {
  final DeliveryDay day;

  /// En la pantalla de inicio se dice el día; al pedir ya se sabe.
  final bool showDate;
  final EdgeInsetsGeometry margin;
  const PickupDayNotice({super.key, required this.day, this.showDate = true, this.margin = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final p = day.pickup!;
    return _PickupCard(
      margin: margin,
      title: showDate ? '${capitalize(dayLabel(day.date))}: entrega en ${p.name}' : 'Entrega en ${p.name}',
      body: 'Estos horarios son solo para entrega en ${p.name}, no a domicilio. '
          'Te avisamos cuando vayamos en camino y cuando ya estemos ahí.',
      notes: p.notes,
    );
  }
}

/// El cliente eligió "Entrega especial en Acuity" en un día a domicilio.
class ChosenPickupNotice extends StatelessWidget {
  final PickupPoint point;
  final EdgeInsetsGeometry margin;
  const ChosenPickupNotice({super.key, required this.point, this.margin = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) => _PickupCard(
        margin: margin,
        title: 'Entrega especial en ${point.name}',
        body: 'Te lo llevamos a ${point.name}, sin costo de envío. '
            'Te avisamos cuando vayamos en camino y cuando ya estemos ahí.',
        notes: point.notes,
      );
}

class _PickupCard extends StatelessWidget {
  final String title;
  final String body;
  final String notes;
  final EdgeInsetsGeometry margin;
  const _PickupCard({required this.title, required this.body, required this.notes, required this.margin});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      margin: margin,
      color: const Color(0xFFFFF1CF),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('📍', style: TextStyle(fontSize: 26, height: 1.1)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(body, style: theme.textTheme.bodySmall),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(notes,
                      style:
                          theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700, color: Pan.cacao)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Próximos días especiales que se pueden pedir (para la pantalla de inicio).
List<DeliveryDay> upcomingPickupDays(List<DeliveryDay> days, DateTime now) => [
      for (final d in orderableDays(days, now))
        if (d.isPickup) d
    ];
