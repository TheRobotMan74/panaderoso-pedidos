import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/ui/owner/day_calendar.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  Future<List<String>> pump(WidgetTester t, {DateTime? initial}) async {
    final taps = <String>[];
    await t.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: DayCalendar(
            // Para "Cambiar fecha": también días que ya pasaron.
            first: DateTime(2026, 11, 20),
            last: DateTime(2027, 1, 10),
            initialMonth: initial,
            picked: const {'2026-12-12'},
            repartos: const {'2026-12-08': 1, '2026-12-12': 2},
            legend: 'Hubo o hay reparto',
            onToggle: taps.add,
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    return taps;
  }

  testWidgets('abre en el mes del pedido y se elige un día que ya pasó', (t) async {
    final taps = await pump(t, initial: DateTime(2026, 12, 12));
    expect(find.text('Diciembre 2026'), findsOneWidget);
    expect(find.text('Hubo o hay reparto'), findsOneWidget);
    await t.tap(find.text('8'));
    expect(taps, ['2026-12-08']);
  });

  testWidgets('no pasa de los meses permitidos ni deja tocar días fuera', (t) async {
    final taps = await pump(t, initial: DateTime(2026, 12, 12));
    await t.tap(find.byTooltip('Mes anterior'));
    await t.pumpAndSettle();
    expect(find.text('Noviembre 2026'), findsOneWidget);
    // Antes del 20 de noviembre no se puede.
    await t.tap(find.text('19'));
    await t.tap(find.text('25'));
    expect(taps, ['2026-11-25']);
    // Ya no hay mes anterior.
    final back = t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_left_rounded));
    expect(back.onPressed, isNull);
    await t.tap(find.byTooltip('Mes siguiente'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Mes siguiente'));
    await t.pumpAndSettle();
    expect(find.text('Enero 2027'), findsOneWidget);
    final next = t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right_rounded));
    expect(next.onPressed, isNull);
  });

  testWidgets('un mes fuera del rango abre en el más cercano', (t) async {
    await pump(t, initial: DateTime(2027, 6, 1));
    expect(find.text('Enero 2027'), findsOneWidget);
  });
}
