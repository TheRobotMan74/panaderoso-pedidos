import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/owner/sales_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

/// Martes 1 de diciembre de 2026.
final _now = DateTime(2026, 12, 1, 10);

BakeryOrder _o(
  String date, {
  String customer = 'ana',
  String name = 'Ana',
  OrderStatus status = OrderStatus.entregado,
  PaymentMethod pay = PaymentMethod.efectivo,
  bool collected = true,
  bool verified = false,
  List<OrderItem>? items,
  int qty = 2,
  int fee = 0,
  String slot = '08:00',
}) => BakeryOrder(
  id: '',
  customerId: customer,
  customerName: name,
  phone: '',
  address: '',
  items: items ?? [OrderItem(productId: 'choc', name: 'Chocolatín', price: 35, qty: qty)],
  deliveryDate: date,
  slot: slot,
  paymentMethod: pay,
  status: status,
  cashCollected: collected,
  paymentVerified: verified,
  shippingFee: fee,
);

MarketSale _v(
  String date,
  double total, {
  String market = 'm1',
  bool cancelled = false,
  List<OrderItem>? items,
}) => MarketSale(
  id: '',
  marketId: market,
  date: date,
  items: items ?? [OrderItem(productId: 'choc', name: 'Chocolatín', price: total, qty: 1)],
  total: total,
  cancelled: cancelled,
);

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('SalesPeriod', () {
    test('la semana va de lunes a domingo', () {
      final w = SalesPeriod.containing(SalesRange.semana, _now);
      expect(w.from, '2026-11-30');
      expect(w.to, '2026-12-07');
      expect(w.length, 7);
      expect(w.contains('2026-12-06'), isTrue);
      expect(w.contains('2026-12-07'), isFalse);
      // Un domingo es el último día de su semana, no el primero de la siguiente.
      expect(SalesPeriod.containing(SalesRange.semana, DateTime(2026, 12, 6)).from, '2026-11-30');
      // Los repartos extra del mismo día ("-2") cuentan en su fecha.
      expect(w.contains('2026-12-02-2'), isTrue);
    });

    test('mes, año y moverse para atrás', () {
      final m = SalesPeriod.containing(SalesRange.mes, _now);
      expect((m.from, m.to), ('2026-12-01', '2027-01-01'));
      expect(m.shift(-1).from, '2026-11-01');
      expect(m.shift(-12).from, '2025-12-01');
      final y = SalesPeriod.containing(SalesRange.anio, _now);
      expect((y.from, y.to), ('2026-01-01', '2027-01-01'));
      expect(SalesPeriod.containing(SalesRange.semana, _now).shift(-1).from, '2026-11-23');
    });

    test('el periodo de hoy se compara contra los mismos días del anterior', () {
      final w = SalesPeriod.containing(SalesRange.semana, _now);
      final prev = w.previousToDate(_now);
      // Hoy es martes: lunes y martes de la semana pasada.
      expect((prev.from, prev.to), ('2026-11-23', '2026-11-25'));
      expect(prev.isPartial, isTrue);
      // Un periodo que ya terminó se compara completo.
      final full = w.shift(-1).previousToDate(_now);
      expect((full.from, full.to), ('2026-11-16', '2026-11-23'));
      expect(full.isPartial, isFalse);
      // El 31 de marzo contra febrero: no se pasa de febrero.
      final mar = SalesPeriod.containing(SalesRange.mes, DateTime(2027, 3, 31));
      expect(mar.previousToDate(DateTime(2027, 3, 31)).to, '2027-03-01');
      expect(SalesPeriod.containing(SalesRange.mes, _now).previousToDate(_now).to, '2026-11-02');
    });

    test('no deja ir a un periodo que todavía no empieza', () {
      final w = SalesPeriod.containing(SalesRange.semana, _now);
      expect(w.isFuture(_now), isFalse);
      expect(w.shift(1).isFuture(_now), isTrue);
    });
  });

  group('SalesStats', () {
    test('solo cuenta lo entregado; lo que falta va aparte', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, _now),
        orders: [
          _o('2026-11-30', qty: 4), // entregado: $140
          _o('2026-11-30', status: OrderStatus.cancelado, qty: 10),
          _o('2026-12-02', status: OrderStatus.confirmado, qty: 3), // por entregar
          _o('2026-12-01', status: OrderStatus.enCamino, qty: 1), // hoy, por entregar
          _o('2026-11-20', qty: 50), // otra semana
        ],
        now: _now,
      );
      expect(s.total, 140);
      expect(s.orders, 1);
      expect(s.pieces, 4);
      expect(s.upcomingCount, 2);
      expect(s.upcoming, 140);
      expect(s.upcomingPieces, 4);
      expect(s.unmarked, 0);
    });

    test('pedidos de días pasados sin marcar entregados no cuentan, pero se avisan', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, _now),
        orders: [_o('2026-11-30', status: OrderStatus.recibido)],
        now: _now,
      );
      expect(s.total, 0);
      expect(s.unmarked, 1);
      expect(s.upcomingCount, 0);
      expect(salesInsights(s).first, contains('sin marcar como entregado'));
    });

    test('junta pedidos y mercadito; el café no cuenta como pieza de pan', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, _now),
        orders: [
          _o('2026-11-30', qty: 2, fee: 10), // $80 con envío
          _o('2026-12-01', pay: PaymentMethod.transferencia, verified: false, qty: 1), // $35, sin verificar
        ],
        sales: [
          _v(
            '2026-11-30',
            25,
            items: const [OrderItem(productId: 'extra-cafe', name: 'Café', price: 25, qty: 1)],
          ),
          _v(
            '2026-11-30',
            70,
            items: const [OrderItem(productId: 'choc', name: 'Chocolatín', price: 35, qty: 2)],
          ),
          _v('2026-11-30', 999, cancelled: true),
        ],
        markets: const [
          Market(
            id: 'm1',
            date: '2026-11-30',
            items: [
              MarketItem(productId: 'choc', name: 'Chocolatín', price: 35, qty: 10),
              MarketItem(productId: 'extra-cafe', name: 'Café', price: 25, qty: 16),
            ],
          ),
        ],
        now: _now,
      );
      expect(s.delivery, 115);
      expect(s.market, 95);
      expect(s.total, 210);
      expect(s.marketSales, 2);
      expect(s.pieces, 2 + 1 + 2);
      expect(s.shipping, 10);
      expect(s.cash, 80 + 95);
      expect(s.transfer, 35);
      expect(s.unpaid, 35);
      expect(s.unpaidCount, 1);
      expect(s.collected, 175);
      // Lunes: $80 a domicilio + $95 mercadito.
      expect(s.buckets.length, 7);
      expect(s.buckets[0].delivery, 80);
      expect(s.buckets[0].market, 95);
      expect(s.buckets[1].total, 35);
      expect(s.bestBucket!.start, DateTime(2026, 11, 30));
      // Del mercadito: 2 de 10 panes (el café no entra en la cuenta).
      expect(s.markets, 1);
      expect(s.marketBrought, 10);
      expect(s.marketSold, 2);
      expect(s.marketLeft, 8);
      expect(s.marketSellThrough, closeTo(0.2, 1e-9));
      // El café va al final de la lista de panes.
      expect(s.products.map((p) => p.name), ['Chocolatín', 'Café']);
      expect(s.products.last.extra, isTrue);
      expect(s.products.first.pieces, 5);
      expect(s.products.first.money, 175);
      expect(s.saleDays, 2);
    });

    test('regalos, sabores y horarios', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.mes, _now.subtract(const Duration(days: 5))),
        orders: [
          _o(
            '2026-11-10',
            slot: '08:30',
            items: const [
              OrderItem(
                productId: 'd',
                name: 'Dona',
                price: 20,
                qty: 3,
                flavors: {'Chocolate': 2, 'Glaseado': 1},
              ),
              OrderItem(productId: 'choc', name: 'Chocolatín', price: 35, qty: 1, gift: 'lealtad'),
            ],
          ),
          _o(
            '2026-11-12',
            slot: '08:00',
            items: const [
              OrderItem(productId: 'd', name: 'Dona', price: 20, qty: 2, flavors: {'Chocolate': 2}),
            ],
          ),
          _o('2026-11-12', slot: '10:00', qty: 4),
        ],
        now: _now,
      );
      expect(s.giftPieces, 1);
      final dona = s.products.firstWhere((p) => p.name == 'Dona');
      expect(dona.pieces, 5);
      expect(dona.money, 100);
      expect(dona.flavors, {'Chocolate': 4, 'Glaseado': 1});
      final choc = s.products.firstWhere((p) => p.name == 'Chocolatín');
      expect(choc.pieces, 5);
      expect(choc.gifts, 1);
      expect(choc.money, 140);
      expect(s.hours.map((h) => (h.hour, h.pieces, h.orders)), [(8, 6, 2), (10, 4, 1)]);
      expect(s.buckets.length, 30);
      expect(s.buckets[9].start, DateTime(2026, 11, 10));
    });

    test('días fuertes: promedio por día que vendes', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.mes, DateTime(2026, 11, 15)),
        orders: [
          // Dos lunes: $70 y $140 → $105 por lunes.
          _o('2026-11-02', qty: 2),
          _o('2026-11-09', qty: 4),
          // Un sábado de $350.
          _o('2026-11-14', qty: 10),
        ],
        now: _now,
      );
      final lunes = s.weekdays[0];
      expect((lunes.days, lunes.total, lunes.average), (2, 210.0, 105.0));
      expect(s.strongDays.map((w) => w.weekday), [6, 1]);
      final lines = salesInsights(s, max: 10);
      expect(lines.any((l) => l.startsWith('Los sábados vendes en promedio') && l.contains('lunes')), isTrue);
      expect(lines.any((l) => l.startsWith('Tu mejor día fue el sábado 14 de noviembre')), isTrue);
    });

    test('clientes: los mejores, los nuevos y los anotados a mano', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, _now),
        orders: [
          _o('2026-11-10', customer: 'ana', qty: 1), // Ana ya había pedido antes
          _o('2026-11-30', customer: 'ana', qty: 2),
          _o('2026-12-01', customer: 'beto', name: 'Beto', qty: 6),
          // Pedido a mano (sin cuenta): se reconoce por el nombre.
          _o('2026-11-30', customer: '', name: 'Doña Lupe ', qty: 18),
          _o('2026-12-01', customer: '', name: 'doña lupe', qty: 2),
        ],
        now: _now,
      );
      expect(s.customers.map((c) => c.name), ['doña lupe', 'Beto', 'Ana']);
      final lupe = s.customers.first;
      expect((lupe.orders, lupe.pieces, lupe.noApp, lupe.isNew), (2, 20, true, true));
      expect(s.customers[1].isNew, isTrue);
      expect(s.customers[2].isNew, isFalse);
      expect(s.newCustomers, 2);
      expect(s.averageOrder, closeTo((2 + 6 + 18 + 2) * 35 / 4, 1e-9));
      expect(salesInsights(s, max: 10).last, 'Llegaron 2 clientes nuevos 🎉 y 1 volvió a pedir.');
    });

    test('el año va por meses', () {
      final s = SalesStats.compute(
        period: SalesPeriod.containing(SalesRange.anio, _now),
        orders: [_o('2026-11-02'), _o('2026-11-30'), _o('2026-12-01'), _o('2025-12-01')],
        now: _now,
      );
      expect(s.buckets.length, 12);
      expect(s.buckets[10].total, 140);
      expect(s.buckets[11].total, 70);
      expect(s.total, 210);
      expect(salesInsights(s).any((l) => l == 'Tu mejor mes fue noviembre: \$140.'), isTrue);
    });
  });

  group('textos', () {
    test('comparación contra el periodo anterior', () {
      final w = SalesPeriod.containing(SalesRange.semana, _now);
      SalesStats st(SalesPeriod p, double total) => SalesStats(period: p, delivery: total);
      final up = changeLabel(st(w, 123), st(w.previousToDate(_now), 100))!;
      expect((up.arrow, up.text, up.sign), ('▲', '23% más que la semana pasada a estas alturas', 1));
      final down = changeLabel(st(w.shift(-1), 50), st(w.shift(-2), 100))!;
      expect((down.arrow, down.text), ('▼', '50% menos que la semana pasada'));
      expect(changeLabel(st(w, 100), st(w.shift(-1), 0)), isNull);
      final m = SalesPeriod.containing(SalesRange.mes, _now).shift(-1);
      expect(changeLabel(st(m, 100), st(m.shift(-1), 100))!.text, 'Igual que el mes pasado');
    });

    test('títulos del periodo', () {
      final w = SalesPeriod.containing(SalesRange.semana, _now);
      expect(periodTitle(w, _now), 'Esta semana');
      expect(periodTitle(w.shift(-1), _now), 'Semana pasada');
      expect(periodSubtitle(w, _now), '30 nov – 6 dic');
      final m = SalesPeriod.containing(SalesRange.mes, _now);
      expect(periodTitle(m.shift(-1), _now), 'Noviembre 2026');
      expect(periodSubtitle(m.shift(-1), _now), 'Mes pasado');
    });

    test('dinero corto y topes redondos de la gráfica', () {
      expect(moneyShort(1250), '\$1,250');
      expect(moneyShort(12500), '\$12.5k');
      expect(moneyShort(20000), '\$20k');
      expect(SalesBarsPainter.niceCeil(1250), 1500);
      expect(SalesBarsPainter.niceCeil(3800), 4000);
      expect(SalesBarsPainter.niceCeil(70), 80);
      expect(SalesBarsPainter.niceCeil(0), 100);
    });

    test('qué barrita queda bajo el dedo', () {
      // 7 barritas en 348 px: 48 de etiquetas + 300 de gráfica.
      expect(SalesBarsPainter.indexAt(10, 348, 7), isNull);
      expect(SalesBarsPainter.indexAt(50, 348, 7), 0);
      expect(SalesBarsPainter.indexAt(347, 348, 7), 6);
      expect(SalesBarsPainter.indexAt(500, 348, 7), 6);
    });
  });

  group('pantalla', () {
    final orders = [
      for (var d = 0; d < 7; d++) ...[
        _o(
          '2026-11-${23 + d}',
          customer: 'c$d',
          name: 'Cliente $d',
          qty: 2 + d,
          slot: d.isEven ? '08:00' : '10:00',
        ),
        _o('2026-11-${23 + d}', customer: 'ana', name: 'Ana', qty: 3, pay: PaymentMethod.transferencia),
      ],
      _o('2026-11-30', qty: 5, collected: false),
      _o('2026-12-02', status: OrderStatus.confirmado, qty: 6),
    ];
    final sales = [_v('2026-11-28', 350), _v('2026-11-28', 70)];

    Future<void> pump(WidgetTester t, SalesPeriod p, {double width = 360, bool settle = true}) async {
      t.view.physicalSize = Size(width * 3, 2400 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildPanTheme(),
          home: Scaffold(
            body: SalesBody(period: p, orders: orders, sales: sales, now: _now),
          ),
        ),
      );
      if (settle) {
        await t.pumpAndSettle();
      } else {
        await t.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('semana pasada en un celular angosto: todo cabe', (t) async {
      await pump(t, SalesPeriod.containing(SalesRange.semana, _now).shift(-1), width: 320);
      expect(t.takeException(), isNull);
      expect(find.text('Vendiste'), findsOneWidget);
      expect(find.text('Ventas por día'), findsOneWidget);
      expect(find.text('Lo que más se vende'), findsOneWidget);
      expect(find.text('Tus mejores clientes'), findsOneWidget);
      expect(find.text('Mercadito'), findsWidgets);
    });

    testWidgets('tocar una barrita enseña su detalle', (t) async {
      await pump(t, SalesPeriod.containing(SalesRange.semana, _now).shift(-1));
      final chart = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is SalesBarsPainter);
      expect(chart, findsOneWidget);
      final box = t.getRect(chart);
      // La última barrita (domingo 29).
      await t.tapAt(Offset(box.right - 10, box.center.dy));
      await t.pumpAndSettle();
      expect(find.text('Domingo 29 de noviembre'), findsOneWidget);
    });

    testWidgets('mes con días fuertes y horarios; sin ventas sale un mensaje', (t) async {
      await pump(t, SalesPeriod.containing(SalesRange.mes, DateTime(2026, 11, 5)));
      expect(t.takeException(), isNull);
      expect(find.text('Tus días más fuertes'), findsOneWidget);
      expect(find.text('Horarios más pedidos'), findsOneWidget);
      // El oso del mensaje se mueve sin parar: no se espera a que se quede quieto.
      await pump(t, SalesPeriod.containing(SalesRange.mes, DateTime(2026, 6, 5)), settle: false);
      expect(find.text('Sin ventas ese mes'), findsOneWidget);
    });
  });
}
