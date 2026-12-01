import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/fold_memory.dart';
import 'package:panaderoso_pedidos/ui/owner/route_map_card.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

BakeryOrder _order(String id, String day, {double? lat, double? lng}) => BakeryOrder(
      id: id,
      customerId: 'c$id',
      customerName: 'Cliente $id',
      phone: '',
      address: '',
      items: const [],
      deliveryDate: day,
      slot: '08:00',
      paymentMethod: PaymentMethod.efectivo,
      lat: lat,
      lng: lng,
    );

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));
  setUp(FoldMemory.resetForTest);

  const acuity = DeliveryDay(
    date: '2026-12-03-2',
    open: true,
    slots: ['07:45'],
    pickup: PickupPoint(name: 'Acuity', lat: 25.72, lng: -100.31),
  );
  const casa = DeliveryDay(date: '2026-12-03', open: true, slots: ['12:00']);
  const manana = DeliveryDay(date: '2026-12-02', open: true, slots: ['08:00']);
  final days = {
    for (final d in [manana, casa, acuity]) d.date: d
  };

  test('nombre del día: hoy, mañana, otro día y repartos extra', () {
    final now = DateTime(2026, 12, 1, 18);
    expect(routeDayName('2026-12-01', days.values, now: now), 'Hoy');
    expect(routeDayName('2026-12-02', days.values, now: now), 'Mañana');
    expect(routeDayName('2026-12-04', days.values, now: now), 'Viernes 4');
    expect(routeDayName('2026-12-03-2', days.values, now: now), 'Jueves 3 · 7:45 · Acuity');
    expect(routeDayName('2026-12-03', days.values, now: now), 'Jueves 3 · 12:00 · a domicilio');
  });

  testWidgets('el mapa empieza plegado, se abre, cambia de día y se recuerda', (tester) async {
    final routes = {
      '2026-12-02': [_order('1', '2026-12-02', lat: 25.7, lng: -100.3)],
      '2026-12-03-2': [_order('2', '2026-12-03-2'), _order('3', '2026-12-03-2')],
      '2026-12-03': [_order('4', '2026-12-03')],
    };
    var selected = '2026-12-02';
    await tester.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: FoldMemory.changes,
          builder: (context, _, _) => StatefulBuilder(
            builder: (context, setState) => ListView(children: [
              RouteMapCard(
                routes: routes,
                selected: selected,
                onSelect: (id) => setState(() => selected = id),
                days: days,
                cfg: const AppConfig(),
                onEdit: (_, _, _) {},
                showMap: false,
              ),
            ]),
          ),
        ),
      ),
    ));

    // Plegado: solo el encabezado con el resumen del día que se ve.
    expect(find.text('Mapa de la ruta'), findsOneWidget);
    expect(find.textContaining(RegExp(r'1\sparada')), findsOneWidget);
    expect(find.text('JUE'), findsNothing);

    await tester.tap(find.text('Mapa de la ruta'));
    await tester.pumpAndSettle();
    expect(FoldMemory.isOpen(routeMapFoldKey, byDefault: false), isTrue);
    // Una tarjeta por reparto; los dos del jueves dicen cuál es cuál.
    expect(find.text('MIÉ'), findsOneWidget);
    expect(find.text('JUE'), findsNWidgets(2));
    expect(find.text('Acuity'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);

    await tester.tap(find.text('Acuity'));
    await tester.pumpAndSettle();
    expect(selected, '2026-12-03-2');
    expect(find.textContaining(RegExp(r'7:45 · Acuity · 2\sparadas')), findsOneWidget);

    // Se vuelve a plegar y así se queda.
    await tester.tap(find.text('Mapa de la ruta'));
    await tester.pumpAndSettle();
    expect(find.text('Acuity'), findsNothing);
    expect(FoldMemory.isOpen(routeMapFoldKey, byDefault: true), isFalse);
  });

  testWidgets('con un solo día no sale la fila de días', (tester) async {
    FoldMemory.set(routeMapFoldKey, true);
    await tester.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: RouteMapCard(
          routes: {
            '2026-12-02': [_order('1', '2026-12-02')],
          },
          selected: 'otro-que-ya-no-esta',
          onSelect: (_) {},
          days: days,
          cfg: const AppConfig(),
          onEdit: (_, _, _) {},
          showMap: false,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('MIÉ'), findsNothing);
    // Si el día elegido ya no tiene pedidos, se ve el más próximo.
    expect(find.textContaining(RegExp(r'1\sparada')), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // deja que se guarde el plegado
  });
}
