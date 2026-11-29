import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/day_requests.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/day_request_sheet.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

DayRequest req(String uid, String date, String band,
        {String place = '',
        Map<String, int> items = const {},
        bool seen = false,
        bool notified = false,
        DateTime? createdAt}) =>
    DayRequest(
      id: DayRequest.idFor(uid, date),
      customerId: uid,
      customerName: uid,
      date: date,
      band: band,
      place: place,
      items: items,
      seen: seen,
      notified: notified,
      createdAt: createdAt,
    );

void main() {
  final now = DateTime(2026, 11, 24, 10);

  test('fechas para sugerir: de mañana a 21 días', () {
    final d = suggestableDates(now);
    expect(d.first, '2026-11-25');
    expect(d.length, requestDaysAhead);
    expect(d.last, '2026-12-15');
  });

  test('agrupa por día, quita los pasados y cuenta horas, lugares y pan', () {
    final groups = groupRequests([
      req('ana', '2026-11-28', 'manana', items: {'Chocolatín': 3}),
      req('beto', '2026-11-28', 'temprano', items: {'Chocolatín': 2, 'Donas': 4}),
      req('caro', '2026-11-28', 'manana', place: 'FIME'),
      req('dan', '2026-11-26', 'tarde'),
      req('eli', '2026-11-20', 'tarde'), // ya pasó
    ], now);
    expect(groups.map((g) => g.date), ['2026-11-26', '2026-11-28']);
    final g = groups[1];
    expect(g.customers, 3);
    expect(g.bands.map((b) => (b.$1.key, b.$2)), [('temprano', 1), ('manana', 2)]);
    expect(g.places, [('', 2), ('FIME', 1)]);
    expect(g.pieces, [('Chocolatín', 5), ('Donas', 4)]);
    expect(g.totalPieces, 9);
    expect(g.suggestedHours, (6 * 60, 12 * 60));
  });

  test('a quién avisar y cuántas nuevas', () {
    final all = [
      req('ana', '2026-11-28', 'manana', seen: true),
      req('beto', '2026-11-28', 'tarde', notified: true, seen: true),
      req('caro', '2026-11-29', 'tarde'),
      req('dan', '2026-11-01', 'tarde'),
    ];
    expect(toNotify(all, ['2026-11-28']).map((r) => r.customerId), ['ana']);
    expect(unseenRequests(all, now), 1);
  });

  test('resumen y nota', () {
    expect(requestSummary(req('a', '2026-11-28', 'manana', items: {'Donas': 1})),
        'En la mañana (9:00 a 12:00) · a domicilio · 1 pieza');
    expect(requestSummary(req('a', '2026-11-28', 'noche', place: 'FIME')),
        'En la noche (18:00 a 21:00) · en FIME');
    expect(cleanRequestNote('  hola   mundo '), 'hola mundo');
    expect(cleanRequestNote('x' * 500).length, requestNoteMaxChars);
  });

  test('id y mapa', () {
    final r = DayRequest.fromMap('u_2026-11-28', {
      'customerId': 'u',
      'date': '2026-11-28',
      'band': 'tarde',
      'items': {'Donas': 2},
    });
    expect(r.pieces, 2);
    expect(DayRequest.idFor('u', '2026-11-28'), r.id);
    expect(r.toMap()['seen'], false);
  });

  group('la tarjeta amarilla de Días de entrega', () {
    DeliveryDay day(String date, {bool open = true, bool closed = false}) =>
        DeliveryDay(date: date, open: open, slots: const ['15:00'], closed: closed);
    final at = DateTime(2026, 11, 24, 9);

    test('se quita sola cuando ya abriste el día y ya les avisaste', () {
      final groups = groupRequests([
        req('ana', '2026-11-30', 'tarde', notified: true, seen: true),
      ], now);
      expect(requestStatus(groups.single, [day('2026-11-30')], now), RequestStatus.atendido);
      expect(needingAttention(groups, [day('2026-11-30')], const {}, now), isEmpty);
    });

    test('sigue mientras no abres el día o falta avisar', () {
      final groups = groupRequests([
        req('ana', '2026-11-30', 'tarde'),
        req('beto', '2026-12-02', 'manana'),
      ], now);
      final days = [day('2026-11-30')];
      expect(requestStatus(groups[0], days, now), RequestStatus.faltaAvisar);
      expect(requestStatus(groups[1], days, now), RequestStatus.porAbrir);
      expect(needingAttention(groups, days, const {}, now).map((g) => g.date), ['2026-11-30', '2026-12-02']);
    });

    test('un segundo reparto (fecha-2), pausado o ya repartiendo cuenta como abierto', () {
      final g = groupRequests([req('ana', '2026-11-30', 'tarde')], now).single;
      expect(requestStatus(g, [day('2026-11-30-2')], now), RequestStatus.faltaAvisar);
      // Ya no se puede pedir: no tiene caso avisarles, ya no estorba.
      expect(requestStatus(g, [day('2026-11-30', open: false)], now), RequestStatus.atendido);
      expect(requestStatus(g, [day('2026-11-30', closed: true)], now), RequestStatus.atendido);
    });

    test('quitarla a mano: se va hasta que alguien más pide ese día', () {
      final first = groupRequests([req('ana', '2026-12-02', 'tarde', createdAt: at)], now);
      final changes = dismissChanges(first, {'2026-11-20': at}, now);
      // De paso se borra la fecha que ya pasó.
      expect(changes, {'2026-11-20': null, '2026-12-02': at});
      final dismissed = {'2026-12-02': at};
      expect(isDismissed(first.single, dismissed), isTrue);
      expect(needingAttention(first, const [], dismissed, now), isEmpty);

      final later = groupRequests([
        req('ana', '2026-12-02', 'tarde', createdAt: at),
        req('beto', '2026-12-02', 'manana', createdAt: at.add(const Duration(hours: 3))),
      ], now);
      expect(isDismissed(later.single, dismissed), isFalse);
      expect(needingAttention(later, const [], dismissed, now).single.customers, 2);
    });

    test('hasta cuándo: la sugerencia más nueva, o ahorita si no trae hora', () {
      final g = groupRequests([
        req('ana', '2026-12-02', 'tarde', createdAt: at),
        req('beto', '2026-12-02', 'tarde', createdAt: at.add(const Duration(minutes: 5))),
        req('caro', '2026-12-02', 'tarde'),
      ], now)
          .single;
      expect(dismissUntil(g, now), at.add(const Duration(minutes: 5)));
      final sinHora = groupRequests([req('ana', '2026-12-02', 'tarde')], now).single;
      expect(dismissUntil(sinHora, now), now);
      expect(isDismissed(sinHora, {'2026-12-02': now}), isTrue);
    });
  });
  group('del aviso al pedido', () {
    // Sábado 12 de diciembre, 18:00 a 21:00, como el de Clara.
    DeliveryDay day(String id, List<String> slots, {PickupPoint? pickup, bool open = true}) =>
        DeliveryDay(date: id, open: open, slots: slots, pickup: pickup);
    BakeryOrder order(String uid, String date, {OrderStatus status = OrderStatus.recibido}) => BakeryOrder(
          id: '$uid-$date',
          customerId: uid,
          customerName: uid,
          phone: '',
          address: '',
          items: const [],
          deliveryDate: date,
          slot: '18:00',
          paymentMethod: PaymentMethod.efectivo,
          status: status,
        );
    final clara = req('clara', '2026-12-12', 'noche', items: {'Chocolatín': 10}, notified: true);
    final sabado = day('2026-12-12', ['18:00', '19:00', '20:00']);

    test('una sugerencia avisada no es pedido: sale "Pedir esto" hasta que pide', () {
      expect(readyToOrder([clara], [sabado], const [], now).single.id, clara.id);
      // Ya pidió (en cualquier reparto de esa fecha): ya no sale.
      expect(readyToOrder([clara], [sabado], [order('clara', '2026-12-12')], now), isEmpty);
      expect(readyToOrder([clara], [sabado], [order('clara', '2026-12-12-2')], now), isEmpty);
      // Si lo canceló, vuelve a salir.
      expect(
        readyToOrder([clara], [sabado], [order('clara', '2026-12-12', status: OrderStatus.cancelado)], now),
        hasLength(1),
      );
      // Día cerrado, pausado o que no se abrió: no sale.
      expect(readyToOrder([clara], [day('2026-12-12', ['18:00'], open: false)], const [], now), isEmpty);
      expect(readyToOrder([clara], const [], const [], now), isEmpty);
    });

    test('quién ya pidió, para el dueño', () {
      final who = customersWhoOrdered('2026-12-12', [
        order('clara', '2026-12-12-2'),
        order('beto', '2026-12-12', status: OrderStatus.cancelado),
        order('ana', '2026-12-13'),
      ]);
      expect(who, {'clara'});
    });

    test('reparto y horario: el de su lugar y su franja', () {
      final fime = PickupPoint(name: 'FIME', lat: 0, lng: 0);
      final temprano = day('2026-12-12', ['07:45'], pickup: fime);
      final noche = day('2026-12-12-2', ['18:00', '19:00', '20:00']);
      expect(dayForRequest(clara, [temprano, noche], now)!.date, '2026-12-12-2');
      expect(slotForRequest(clara, noche), '18:00');
      final enFime = req('caro', '2026-12-12', 'temprano', place: 'FIME');
      expect(dayForRequest(enFime, [temprano, noche], now)!.date, '2026-12-12');
      // Nada en su franja: se queda el día pero él elige la hora.
      final tarde = req('dan', '2026-12-12', 'manana');
      expect(dayForRequest(tarde, [noche], now)!.date, '2026-12-12-2');
      expect(slotForRequest(tarde, noche), isNull);
      expect(dayForRequest(clara, [day('2026-12-13', ['18:00'])], now), isNull);
    });

    testWidgets('tarjeta "¡Abrimos el día que pediste!": Pedir esto y quitarla', (tester) async {
      await initializeDateFormatting('es_MX');
      var pedir = 0, quitar = 0;
      Future<void> pump(double width) async {
        tester.view.physicalSize = Size(width, 700);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(MaterialApp(
          theme: buildPanTheme(),
          home: Scaffold(
            body: AskedDayCard(
              request: clara,
              day: sabado,
              onOrder: () => pedir++,
              onDrop: () => quitar++,
            ),
          ),
        ));
        await tester.pumpAndSettle();
      }

      addTearDown(tester.view.reset);
      await pump(320); // celular chico: que quepa sin errores
      expect(find.textContaining('sábado 12 de diciembre'), findsOneWidget);
      expect(find.textContaining('10 Chocolatín'), findsOneWidget);
      expect(find.textContaining('18:00 a 19:00, a domicilio'), findsOneWidget);
      await tester.tap(find.text('Pedir esto'));
      expect(pedir, 1);
      await tester.tap(find.byTooltip('Ya no lo quiero'));
      expect(quitar, 1);
    });

    test('el pan que pidió, con los productos del menú', () {
      const choco = Product(id: 'c', name: 'Chocolatín', price: 35);
      const dona = Product(id: 'd', name: 'Dona', price: 25, available: false);
      final r = req('eli', '2026-12-12', 'noche', items: {'chocolatín ': 10, 'Dona': 2, 'Oreja': 3});
      final got = requestProducts(r, [choco, dona]);
      expect(got.single.$1.id, 'c');
      expect(got.single.$2, 10);
      expect(requestItemsText(clara), '10 Chocolatín');
    });
  });
}
