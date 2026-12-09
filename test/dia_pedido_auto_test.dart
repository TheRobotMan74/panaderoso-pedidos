import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/cart.dart';
import 'package:panaderoso_pedidos/logic/day_requests.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/day_request_sheet.dart';
import 'package:panaderoso_pedidos/ui/owner/day_requests_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

// El cliente pide un día que no está abierto y deja todo listo: si el dueño dice
// que sí, su pedido se hace solo; si dice que no, le sale claro que no habrá pan.

const choco = Product(id: 'choco', name: 'Chocolatín', price: 30);
const donas = Product(id: 'donas', name: 'Donas', price: 25);

const listo = DayRequestOrder(
  items: [
    OrderItem(productId: 'choco', name: 'Chocolatín', price: 30, qty: 4),
    OrderItem(productId: 'donas', name: 'Donas', price: 25, qty: 2, flavors: {'Chocolate': 1, 'Caramelo': 1}),
  ],
  payment: PaymentMethod.efectivo,
  addressId: 'casa',
  address: 'Calle 1 #23',
  lat: 25.7,
  lng: -100.3,
);

DayRequest req(
  String uid,
  String date, {
  DayRequestOrder? order,
  DayRequestState state = DayRequestState.esperando,
  bool notified = false,
  String reason = '',
}) =>
    DayRequest(
      id: DayRequest.idFor(uid, date),
      customerId: uid,
      customerName: uid,
      date: date,
      band: 'manana',
      items: const {'Chocolatín': 4},
      order: order,
      state: state,
      notified: notified || state != DayRequestState.esperando,
      reason: reason,
    );

void main() {
  final now = DateTime(2026, 12, 8, 10);
  final sabado = DeliveryDay(date: '2026-12-12', open: true, slots: const ['09:00', '10:00', '11:00']);

  group('lo que deja listo el cliente', () {
    test('se guarda y se lee igual (pan con sabores, pago y dirección)', () {
      final r = req('clara', '2026-12-12', order: listo);
      final m = r.toMap();
      expect(m['pedido'], isA<Map>());
      expect((m['pedido'] as Map)['paymentMethod'], 'efectivo');
      final back = DayRequest.fromMap(r.id, {...m, 'createdAt': null});
      expect(back.order!.items.map((i) => (i.productId, i.qty)), [('choco', 4), ('donas', 2)]);
      expect(back.order!.items[1].flavors, {'Chocolate': 1, 'Caramelo': 1});
      expect(back.order!.payment, PaymentMethod.efectivo);
      expect(back.order!.address, 'Calle 1 #23');
      expect(back.order!.pieces, 6);
      expect(back.order!.subtotal, 170);
      expect(back.autoOrder, isTrue);
      expect(back.state, DayRequestState.esperando);
    });

    test('la versión vieja (solo sugería) no manda "pedido"', () {
      final m = req('beto', '2026-12-12').toMap();
      expect(m.containsKey('pedido'), isFalse);
      expect(DayRequest.fromMap('x', m).order, isNull);
    });

    test('en qué quedó: lo pone el servidor', () {
      DayRequest read(Map<String, Object?> extra) => DayRequest.fromMap('x', {
            ...req('clara', '2026-12-12', order: listo).toMap(),
            ...extra,
          });
      expect(read({'estado': 'pedido', 'orderId': 'o1'}).state, DayRequestState.pedido);
      expect(read({'estado': 'pedido', 'orderId': 'o1'}).orderId, 'o1');
      expect(read({'estado': 'rechazada'}).state, DayRequestState.rechazada);
      final f = read({'estado': 'fallo', 'motivo': 'Ya no quedan panes.'});
      expect(f.state, DayRequestState.fallo);
      expect(f.reason, 'Ya no quedan panes.');
      expect(f.autoOrder, isFalse);
    });
  });

  test('el carrito se llena con lo que dejó listo (con sabores, sin agotados)', () {
    final cart = Cart();
    expect(cart.fillFrom(listo.items, const [choco, donas]), 2);
    expect(cart.qtyOf('choco'), 4);
    expect(cart.flavorQty('donas', 'Chocolate'), 1);
    expect(cart.flavorQty('donas', 'Caramelo'), 1);
    expect(cart.pieces, 6);
    // Las donas se agotaron: solo va el chocolatín.
    expect(
        cart.fillFrom(
            listo.items, const [choco, Product(id: 'donas', name: 'Donas', price: 25, available: false)]),
        1);
    expect(cart.qtyOf('donas'), 0);
    // Y se copia igual de "Tu pedido" a "Pedir para otro día".
    final otro = Cart()..copyFrom(cart);
    expect(otro.items.single.qty, 4);
  });

  group('dueño: sí o no', () {
    test('esperando: los que no tienen respuesta; ya contestados no cuentan', () {
      final g = groupRequests([
        req('ana', '2026-12-12', order: listo),
        req('beto', '2026-12-12'),
        req('caro', '2026-12-12', order: listo, state: DayRequestState.pedido),
      ], now)
          .single;
      expect(g.pending.map((r) => r.customerId), ['ana', 'beto']);
      expect(g.autoOrders.map((r) => r.customerId), ['ana']);
      expect(toNotify(g.requests, ['2026-12-12']).map((r) => r.customerId), ['ana', 'beto']);
    });

    test('les dijiste que no: el día queda atendido y se va a "Ya atendidos"', () {
      final g = groupRequests([
        req('ana', '2026-12-12', order: listo, state: DayRequestState.rechazada),
        req('beto', '2026-12-12', state: DayRequestState.rechazada),
      ], now)
          .single;
      expect(requestStatus(g, const [], now), RequestStatus.atendido);
      expect(needingAttention([g], const [], const {}, now), isEmpty);
      expect(requestDoneReason(g, const [], null, const {}), RequestDoneReason.lesDijisteQueNo);
      expect(doneReasonText(RequestDoneReason.lesDijisteQueNo, 2), '❌ Les avisaste que no habrá pan');
      // Si alguien más pide ese día después, vuelve a salir.
      final otra = groupRequests([...g.requests, req('dan', '2026-12-12', order: listo)], now).single;
      expect(requestStatus(otra, const [], now), RequestStatus.porAbrir);
    });

    test('lo que contesta el servidor', () {
      final a = DayAnswer.fromMap({
        'hechos': ['Clara', 'Ana'],
        'fallos': [
          {'nombre': 'Pedro', 'motivo': 'Solo quedan 2 de Chocolatín para ese día. Ajusta tu pedido.'},
        ],
        'avisados': ['Luis'],
        'yaTenian': ['Mari'],
        'sinAvisos': 1,
      });
      expect(a.done, ['Clara', 'Ana']);
      expect(a.failed.single.$1, 'Pedro');
      expect(a.told, ['Luis']);
      expect(a.already, ['Mari']);
      expect(a.noPush, 1);
      expect(
          DayAnswer.fromMap({
            'rechazadas': ['Clara']
          }).rejected,
          ['Clara']);
      expect(const DayAnswer().isEmpty, isTrue);
    });
  });

  group('cliente', () {
    test('"Pedir esto" solo si no se pudo hacer solo (o si es de la versión vieja)', () {
      final mine = [
        req('a', '2026-12-12', order: listo), // espera que el dueño diga que sí
        req('b', '2026-12-12', order: listo, state: DayRequestState.fallo, reason: 'Ya no quedan.'),
        req('c', '2026-12-12', notified: true), // versión vieja, ya avisado
        req('d', '2026-12-12', order: listo, state: DayRequestState.rechazada),
        req('e', '2026-12-12', order: listo, state: DayRequestState.pedido),
      ];
      expect(readyToOrder(mine, [sabado], const [], now).map((r) => r.customerId), ['b', 'c']);
    });

    test('"no habrá pan" sale hasta que pasa el día; Mis pedidos enseña lo que no es pedido', () {
      final mine = [
        req('a', '2026-12-12', order: listo),
        req('b', '2026-12-10', order: listo, state: DayRequestState.rechazada),
        req('c', '2026-12-05', order: listo, state: DayRequestState.rechazada), // ya pasó
        req('d', '2026-12-12', order: listo, state: DayRequestState.pedido),
        req('e', '2026-12-12'), // versión vieja: no va en Mis pedidos
      ];
      expect(rejectedDays(mine, now).map((r) => r.customerId), ['b']);
      expect(dayOrdersToShow(mine, now).map((r) => r.customerId), ['b', 'a']);
      expect(requestStateText(mine[0]), contains('se hace solo'));
      expect(requestStateText(mine[1]), contains('no habrá pan'));
    });

    Future<void> pump(WidgetTester tester, Widget child) async {
      await initializeDateFormatting('es_MX');
      tester.view.physicalSize = const Size(380, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: [child])),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('tarjeta "El sábado 12 no habrá pan": Entendido y Pedir otro día', (tester) async {
      var ok = 0, otro = 0;
      await pump(
        tester,
        NoBreadDayCard(
          request: req('a', '2026-12-12', order: listo, state: DayRequestState.rechazada),
          onOk: () => ok++,
          onOtherDay: () => otro++,
        ),
      );
      expect(find.text('El sábado 12 de diciembre no habrá pan'), findsOneWidget);
      expect(find.textContaining('no tienes que pagar nada'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.tap(find.text('Pedir otro día'));
      expect((ok, otro), (1, 1));
    });

    testWidgets('en Mis pedidos: esperando, con su pan y sabores', (tester) async {
      await pump(tester, DayOrderRequestTile(request: req('a', '2026-12-12', order: listo)));
      expect(find.text('Sábado 12 de diciembre'), findsOneWidget);
      expect(find.text('4 Chocolatín · 2 Donas (1 Chocolate, 1 Caramelo)'), findsOneWidget);
      expect(find.textContaining('si abrimos, tu pedido se hace solo'), findsOneWidget);
    });

    testWidgets('"Pedir esto" cuando no se pudo hacer solo dice por qué', (tester) async {
      await pump(
        tester,
        AskedDayCard(
          request: req('a', '2026-12-12',
              order: listo, state: DayRequestState.fallo, reason: 'Ya no quedan panes.'),
          day: sabado,
          onOrder: () {},
          onDrop: () {},
        ),
      );
      expect(find.text('Tu pedido no se pudo hacer solo: Ya no quedan panes.'), findsOneWidget);
      expect(find.text('Pídelo aquí con un toque.'), findsOneWidget);
    });
  });

  group('tarjeta del dueño', () {
    Future<void> pumpCard(WidgetTester tester, List<DayRequest> requests, RequestStatus status) async {
      await initializeDateFormatting('es_MX');
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final g = groupRequests(requests, now).single;
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: Scaffold(
          body: ListView(
              children: [RequestedDayCard(day: g, most: g.customers, status: status, onOpen: () {})]),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('sin abrir: "Sí, abrir este día" o "No habrá pan ese día"', (tester) async {
      await pumpCard(tester, [req('ana', '2026-12-12', order: listo)], RequestStatus.porAbrir);
      expect(find.text('Sí, abrir este día'), findsOneWidget);
      expect(find.text('No habrá pan ese día'), findsOneWidget);
      expect(find.textContaining('sus pedidos se hacen solos'), findsOneWidget);
      // "No" pregunta antes y enseña el aviso que les llega.
      await tester.tap(find.text('No habrá pan ese día'));
      await tester.pumpAndSettle();
      expect(find.text('¿No habrá pan el sábado 12 de diciembre?'), findsOneWidget);
      expect(find.text('😔 El sábado 12 de diciembre no habrá pan'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    });

    testWidgets('ya abierto: "Hacer sus pedidos" pregunta y dice qué se hace', (tester) async {
      await pumpCard(
        tester,
        [req('ana', '2026-12-12', order: listo), req('beto', '2026-12-12')],
        RequestStatus.faltaAvisar,
      );
      expect(find.text('Hacer sus pedidos (2)'), findsOneWidget);
      expect(find.text('Decirles que no'), findsOneWidget);
      await tester.tap(find.text('Hacer sus pedidos (2)'));
      await tester.pumpAndSettle();
      expect(find.text('2 clientes pidieron el sábado 12 de diciembre'), findsOneWidget);
      expect(find.text('• ana: 6 piezas · en la mañana'), findsOneWidget);
      expect(find.text('• beto: solo sugirió el día, le avisamos para que pida'), findsOneWidget);
      expect(find.text('Sí, hacer sus pedidos'), findsOneWidget);
      await tester.tap(find.text('Ahora no'));
      await tester.pumpAndSettle();
    });

    testWidgets('les dijiste que no: lo dice en la tarjeta y en cada quien', (tester) async {
      await pumpCard(
        tester,
        [req('ana', '2026-12-12', order: listo, state: DayRequestState.rechazada)],
        RequestStatus.atendido,
      );
      expect(find.text('❌ Les avisaste que ese día no habrá pan.'), findsOneWidget);
      await tester.tap(find.text('Quiénes'));
      await tester.pumpAndSettle();
      expect(find.text('❌ Le avisaste que no habrá pan'), findsOneWidget);
    });
  });
}
