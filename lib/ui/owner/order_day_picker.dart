import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/schedule.dart';
import '../../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_calendar.dart';

/// Elegir día y horario de un pedido: lo usan "Pedido sin app"
/// (manual_order_page.dart) y "Cambiar fecha" (move_order_page.dart, que elige
/// el día directo en el calendario de day_calendar.dart).

/// "Hoy", "Ayer", "Mañana" o null.
String? relativeDayName(String date, {DateTime? now}) {
  final n = now ?? DateTime.now();
  if (date == dateKey(n)) return 'Hoy';
  if (date == dateKey(DateTime(n.year, n.month, n.day - 1))) return 'Ayer';
  if (date == dateKey(DateTime(n.year, n.month, n.day + 1))) return 'Mañana';
  return null;
}

/// "Hoy", "Ayer", "Mañana" o "sáb 29 nov", y la hora y el lugar si ese día hubo varios repartos.
String orderDayChipLabel(String id, Iterable<DeliveryDay> days) {
  final date = dayDateOf(id);
  final base =
      relativeDayName(date) ?? DateFormat('EEE d MMM', 'es_MX').format(parseDateKey(date)).replaceAll('.', '');
  final tag = repartoTag(id, days);
  return tag == null ? base : '$base · $tag';
}

/// Calendario para elegir "Otro día…" (de [daysBack] días atrás a [daysAhead]
/// adelante), igual al de "Abrir días". Regresa el id del día: si esa fecha tuvo
/// reparto, el primero de ese día (si hubo varios se cambia con los chips); si
/// no, la fecha.
Future<String?> pickOrderDate(
  BuildContext context, {
  required String selected,
  required List<DeliveryDay> days,
  int daysBack = 45,
  int daysAhead = 30,
  String title = '¿Qué día?',
}) async {
  final now = DateTime.now();
  final repartos = <String, int>{};
  for (final d in days) {
    repartos[d.day] = (repartos[d.day] ?? 0) + 1;
  }
  final current = dayDateOf(selected);
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: MaxWidth(
          maxWidth: Ancho.lectura,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Toca el día en el calendario.',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              DayCalendar(
                first: DateTime(now.year, now.month, now.day - daysBack),
                last: DateTime(now.year, now.month, now.day + daysAhead),
                initialMonth: parseDateKey(current),
                picked: {current},
                repartos: repartos,
                legend: 'Hubo o hay reparto',
                onToggle: (d) => Navigator.pop(ctx, d),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (picked == null) return null;
  final same = days.where((d) => d.day == picked).toList()..sort(compareDays);
  return same.isEmpty ? picked : same.first.date;
}

/// Repartos recientes y los que vienen (más "Otro día…").
class OrderDayChips extends StatelessWidget {
  final List<DeliveryDay> days;
  final String selected;
  final String today;
  final ValueChanged<String> onPick;
  final VoidCallback onOther;
  const OrderDayChips({
    super.key,
    required this.days,
    required this.selected,
    required this.today,
    required this.onPick,
    required this.onOther,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final weekAgo = dateKey(DateTime(now.year, now.month, now.day - 7));
    // La última semana y lo que viene, más hoy aunque no haya reparto.
    final ids = <String>{
      for (final d in [...days]..sort(compareDays))
        if (d.day.compareTo(weekAgo) >= 0) d.date,
    };
    if (!days.any((d) => d.day == today)) ids.add(today);
    ids.add(selected);
    final sorted = ids.toList()..sort((a, b) => compareDayIds(a, b, {for (final d in days) d.date: d}));
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final id in sorted)
          ChoiceChip(
            label: Text(orderDayChipLabel(id, days)),
            selected: id == selected,
            onSelected: (_) => onPick(id),
          ),
        ActionChip(
          avatar: const Icon(Icons.calendar_today_rounded, size: 16),
          label: const Text('Otro día…'),
          onPressed: onOther,
        ),
      ],
    );
  }
}

/// Horario: los del reparto, o si ese día no hubo reparto, una hora aproximada.
class OrderSlotPicker extends StatelessWidget {
  final DeliveryDay? day;
  final String slot;
  final int minutes;
  final ValueChanged<String> onPick;
  const OrderSlotPicker({
    super.key,
    required this.day,
    required this.slot,
    required this.minutes,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final slots = [...?day?.slots]..sort((a, b) => slotMinute(a).compareTo(slotMinute(b)));
    // El horario que ya traía, aunque ese reparto ya no lo tenga.
    if (slots.isNotEmpty && slot.isNotEmpty && !slots.contains(slot)) slots.add(slot);
    if (slots.isNotEmpty) {
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final s in slots)
            ChoiceChip(
              avatar: const Icon(Icons.schedule_rounded, size: 16),
              showCheckmark: false,
              label: Text(slotLabel(s, minutes: day?.slotMinutes ?? minutes)),
              selected: s == slot,
              onSelected: (_) => onPick(s),
            ),
        ],
      );
    }
    final current = slot.isEmpty ? 12 * 60 : slotMinute(slot);
    final choices = {...dayTimeChoices, current}.toList()..sort();
    return Row(
      children: [
        const Icon(Icons.schedule_rounded, size: 18, color: Pan.canela),
        const SizedBox(width: 8),
        const Expanded(child: Text('Hora (más o menos)')),
        DropdownButton<int>(
          value: current,
          menuMaxHeight: 320,
          items: [for (final m in choices) DropdownMenuItem(value: m, child: Text(clockLabel(m)))],
          onChanged: (v) => onPick(slotKey(v!)),
        ),
      ],
    );
  }
}

/// Ojo: con este pedido se pasa el cupo del día (se guarda igual).
class OverQuotaNote extends StatelessWidget {
  final List<(String, int)> over;

  /// "Se guarda igual" / "Se cambia igual".
  final String still;
  const OverQuotaNote({super.key, required this.over, this.still = 'Se guarda igual'});

  @override
  Widget build(BuildContext context) {
    final what = over.map((e) => '${e.$1} por ${e.$2}').join(', ');
    return PanCard(
      color: const Color(0xFFFBE6E1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: Pan.terracota),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Con este pedido te pasas del cupo de $what. $still; '
              'a los clientes de la app les va a salir que ya no hay.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
