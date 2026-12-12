import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/schedule.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';

/// Calendario de un mes para elegir días: lo usan "Abrir días" (varios días, de
/// hoy en adelante) y "Cambiar fecha" / "Pedido sin app" (un día, también de los
/// que ya pasaron). Los días que tienen reparto llevan un puntito por cada reparto.
/// Solo se pueden tocar los días entre [first] y [last].
class DayCalendar extends StatefulWidget {
  final DateTime first;
  final DateTime last;

  /// Fechas marcadas (AAAA-MM-DD).
  final Set<String> picked;

  /// Cuántos repartos hay en cada fecha.
  final Map<String, int> repartos;
  final ValueChanged<String> onToggle;

  /// Mes con el que abre (si no, el de hoy, o el de [first] si hoy queda fuera).
  final DateTime? initialMonth;

  /// Lo que dice abajo junto al puntito.
  final String legend;

  const DayCalendar({
    super.key,
    required this.first,
    required this.last,
    required this.picked,
    required this.repartos,
    required this.onToggle,
    this.initialMonth,
    this.legend = 'Ya tiene reparto',
  });

  @override
  State<DayCalendar> createState() => _DayCalendarState();
}

class _DayCalendarState extends State<DayCalendar> {
  static const _weekdays = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
  late final DateTime _today = () {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }();
  late final DateTime _firstMonth = DateTime(widget.first.year, widget.first.month);
  late final DateTime _lastMonth = DateTime(widget.last.year, widget.last.month);
  late DateTime _month = _clamp(widget.initialMonth ?? _today);

  DateTime _clamp(DateTime d) {
    final m = DateTime(d.year, d.month);
    if (m.isBefore(_firstMonth)) return _firstMonth;
    if (m.isAfter(_lastMonth)) return _lastMonth;
    return m;
  }

  bool get _canBack => _month.isAfter(_firstMonth);
  bool get _canNext => _month.isBefore(_lastMonth);

  void _go(int delta) => setState(() => _month = DateTime(_month.year, _month.month + delta));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = DateTime(_month.year, _month.month);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final lead = first.weekday - 1; // lunes primero
    final cells = lead + daysInMonth;
    final rows = (cells / 7).ceil();
    final from = DateTime(widget.first.year, widget.first.month, widget.first.day);
    final to = DateTime(widget.last.year, widget.last.month, widget.last.day);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
      decoration: BoxDecoration(
        color: Pan.papel,
        borderRadius: BorderRadius.circular(Pan.radio),
        border: Border.all(color: const Color(0xFFEADCC4)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Mes anterior',
                onPressed: _canBack ? () => _go(-1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
                color: Pan.caramelo,
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.rapido),
                  child: Text(
                    capitalize(DateFormat('MMMM yyyy', 'es_MX').format(_month)),
                    key: ValueKey(_month),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium!
                        .copyWith(fontFamily: 'Fraunces', fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Mes siguiente',
                onPressed: _canNext ? () => _go(1) : null,
                icon: const Icon(Icons.chevron_right_rounded),
                color: Pan.caramelo,
              ),
            ],
          ),
          Row(
            children: [
              for (final w in _weekdays)
                Expanded(
                  child: Center(
                    child: Text(w,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Pan.canela)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          for (var r = 0; r < rows; r++)
            Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: Builder(builder: (context) {
                      final n = r * 7 + c - lead + 1;
                      if (n < 1 || n > daysInMonth) return const SizedBox(height: 46);
                      final d = DateTime(_month.year, _month.month, n);
                      final key = dateKey(d);
                      final off = d.isBefore(from) || d.isAfter(to);
                      return _CalendarDay(
                        day: n,
                        selected: widget.picked.contains(key),
                        today: d == _today,
                        disabled: off,
                        repartos: widget.repartos[key] ?? 0,
                        onTap: off ? null : () => widget.onToggle(key),
                      );
                    }),
                  ),
              ],
            ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CalendarDot(),
              const SizedBox(width: 6),
              Text(widget.legend, style: theme.textTheme.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

/// Puntito de "este día tiene reparto".
class CalendarDot extends StatelessWidget {
  final Color color;
  const CalendarDot({super.key, this.color = Pan.caramelo});

  @override
  Widget build(BuildContext context) => Container(
        width: 5,
        height: 5,
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

class _CalendarDay extends StatelessWidget {
  final int day;
  final bool selected;
  final bool today;
  final bool disabled;
  final int repartos;
  final VoidCallback? onTap;
  const _CalendarDay({
    required this.day,
    required this.selected,
    required this.today,
    required this.disabled,
    required this.repartos,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: !disabled,
      selected: selected,
      label: '$day${repartos > 0 ? ', ya tiene $repartos ${repartos == 1 ? 'reparto' : 'repartos'}' : ''}',
      child: Pressable(
        onTap: onTap,
        haptic: true,
        child: SizedBox(
          height: 46,
          child: Center(
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.rapido),
              curve: Motion.curva,
              width: 40,
              height: 42,
              decoration: BoxDecoration(
                gradient: selected ? Pan.gradienteMiel : null,
                borderRadius: BorderRadius.circular(14),
                border: today && !selected ? Border.all(color: Pan.miel, width: 1.6) : null,
                boxShadow: selected
                    ? const [BoxShadow(color: Color(0x44E8960F), blurRadius: 10, offset: Offset(0, 4))]
                    : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '$day',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: selected || today ? FontWeight.w900 : FontWeight.w600,
                      color: disabled ? const Color(0xFFCDBCA6) : Pan.cacao,
                    ),
                  ),
                  SizedBox(
                    height: 7,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < repartos.clamp(0, 3); i++)
                          CalendarDot(color: selected ? Pan.cacao : Pan.caramelo),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
