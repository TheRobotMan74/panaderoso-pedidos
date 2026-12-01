import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/archive.dart';
import 'package:panaderoso_pedidos/logic/credit.dart';
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/credit_widgets.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

BakeryOrder _o({
  int qty = 2,
  int fee = 0,
  double credit = 0,
  PaymentMethod pay = PaymentMethod.efectivo,
  bool collected = false,
  bool verified = false,
  OrderStatus status = OrderStatus.entregado,
}) =>
    BakeryOrder(
      id: '',
      customerId: 'ana',
      customerName: 'Ana',
      phone: '',
      address: '',
      items: [OrderItem(productId: 'choc', name: 'Chocolatín', price: 35, qty: qty)],
      deliveryDate: '2026-12-01',
      slot: '08:00',
      paymentMethod: pay,
      status: status,
      cashCollected: collected,
      paymentVerified: verified,
      shippingFee: fee,
      creditUsed: credit,
    );

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('Saldo a favor', () {
    test('se usa todo lo que alcance, sin pasarse del total', () {
      expect(creditToUse(50, 120), 50);
      expect(creditToUse(200, 120), 120); // sobran 80 para después
      expect(creditToUse(0, 120), 0);
      expect(creditToUse(50, 0), 0);
      expect(creditToUse(-5, 120), 0);
      expect(creditToUse(33.335, 100), 33.34);
    });

    test('la cantidad que escribe el dueño', () {
      expect(parseCreditAmount('70'), 70);
      expect(parseCreditAmount(r'$ 1,200'), 1200);
      expect(parseCreditAmount('0'), isNull);
      expect(parseCreditAmount(''), isNull);
      expect(parseCreditAmount('abc'), isNull);
      expect(parseCreditAmount('-20'), isNull);
      expect(parseCreditAmount('999999'), isNull); // más del tope
    });

    test('se lee del servidor con sus movimientos', () {
      final c = CustomerCredit.fromMap('ana', {
        'monto': 30,
        'movimientos': [
          {
            'tipo': 'agregado',
            'monto': 100,
            'saldo': 100,
            'nota': 'Transfirió 2 veces',
            'fecha': DateTime(2026, 11, 28)
          },
          {'tipo': 'usado', 'monto': -70, 'saldo': 30, 'orderId': 'p1', 'dia': '2026-12-01'},
        ],
      });
      expect(c.balance, 30);
      expect(c.hasBalance, isTrue);
      expect(c.moves.map((m) => m.kind), [CreditKind.added, CreditKind.used]);
      expect(c.newestFirst.first.kind, CreditKind.used);
      expect(c.newestFirst.first.orderId, 'p1');
      expect(c.moves.first.note, 'Transfirió 2 veces');
      expect(CustomerCredit.fromMap('x', null).hasBalance, isFalse);
      expect(creditKindFrom('devuelto'), CreditKind.returned);
      expect(creditKindFrom('quitado'), CreditKind.removed);
    });

    test('el pedido: lo que vale, lo que pagó con saldo y lo que falta', () {
      final parte = BakeryOrder.fromMap('p', {
        'items': [
          {'productId': 'choc', 'name': 'Chocolatín', 'price': 35, 'qty': 4},
        ],
        'shippingFee': 10,
        'saldoUsado': 50,
      });
      expect(parte.total, 150);
      expect(parte.creditUsed, 50);
      expect(parte.toPay, 100);
      expect(parte.paidWithCredit, isFalse);

      final todo = _o(qty: 2, credit: 70);
      expect(todo.toPay, 0);
      expect(todo.paidWithCredit, isTrue);
      expect(_o().paidWithCredit, isFalse);
    });

    test('en el Historial: vendido completo, efectivo solo lo que pagó, y lo del saldo aparte', () {
      final s = SalesSummary.of([
        // $140, pagó $40 con saldo y $100 en efectivo (cobrado).
        _o(qty: 4, credit: 40, collected: true),
        // $70 todo con saldo (el servidor lo marca pagado).
        _o(qty: 2, credit: 70, collected: true, verified: true, pay: PaymentMethod.transferencia),
        // $70, $20 con saldo, falta cobrar $50.
        _o(qty: 2, credit: 20),
      ]);
      expect(s.sold, 280);
      expect(s.credit, 130);
      expect(s.cash, 150);
      expect(s.transfer, 0);
      expect(s.cash + s.transfer + s.credit, s.sold);
      expect(s.unpaid, 50);
      expect(s.unpaidCount, 1);
    });

    test('en Ventas: lo cobrado incluye lo del saldo', () {
      final now = DateTime(2026, 12, 1, 20);
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, now),
        orders: [
          _o(qty: 4, credit: 40, collected: true),
          _o(qty: 2, credit: 70, pay: PaymentMethod.transferencia), // todo con saldo
        ],
        now: now,
      );
      expect(s.delivery, 210);
      expect(s.credit, 110);
      expect(s.cash, 100);
      expect(s.unpaid, 0); // lo pagado con saldo nunca queda "por cobrar"
      expect(s.collected, 210);
    });

    testWidgets('el movimiento se dibuja para el dueño y para el cliente', (tester) async {
      final added = CreditMove(
        kind: CreditKind.added,
        amount: 100,
        balance: 100,
        note: 'Transfirió 2 veces',
        at: DateTime(2026, 11, 28, 9),
      );
      const removed = CreditMove(kind: CreditKind.removed, amount: -30, balance: 70, note: 'Me equivoqué');
      const used =
          CreditMove(kind: CreditKind.used, amount: -70, balance: 0, orderId: 'p1', day: '2026-12-04');
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: Scaffold(
          body: ListView(children: [
            CreditMoveTile(move: added),
            const CreditMoveTile(move: removed),
            const CreditMoveTile(move: used, forCustomer: true),
            const CreditMoveTile(move: removed, forCustomer: true),
          ]),
        ),
      ));
      expect(find.text('Se lo pusiste'), findsOneWidget);
      expect(find.text('Transfirió 2 veces'), findsOneWidget);
      expect(find.text(r'+$100'), findsOneWidget);
      expect(find.text('Lo usaste en tu pedido'), findsOneWidget);
      expect(find.text('Pedido del vie 4 dic'), findsOneWidget);
      // El motivo de quitar es para el dueño: el cliente no lo ve.
      expect(find.text('Me equivoqué'), findsOneWidget);
      expect(find.text('Se quitó'), findsOneWidget);
    });
  });
}
