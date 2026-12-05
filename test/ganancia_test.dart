import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/costs.dart';
import 'package:panaderoso_pedidos/logic/geo.dart';
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/logic/shipping.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/owner/costs_page.dart';
import 'package:panaderoso_pedidos/ui/owner/sales_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

/// Martes 1 de diciembre de 2026.
final _now = DateTime(2026, 12, 1, 10);

const _choc = 'choc';
const _dona = 'dona';

BakeryOrder _o(
  String date, {
  String id = '',
  OrderStatus status = OrderStatus.entregado,
  List<OrderItem>? items,
  int fee = 0,
  double? lat,
  double? lng,
  String slot = '08:00',
}) => BakeryOrder(
  id: id,
  customerId: 'ana',
  customerName: 'Ana',
  phone: '',
  address: '',
  items: items ?? const [OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 2)],
  deliveryDate: date,
  slot: slot,
  paymentMethod: PaymentMethod.efectivo,
  status: status,
  cashCollected: true,
  shippingFee: fee,
  lat: lat,
  lng: lng,
);

ItemCost _cost(String id, double c, {String from = '2026-11-01'}) =>
    ItemCost(id: id, name: id, history: [CostEntry(from, c)]);

CostBook _book(Map<String, double> costs, {bool gas = false, double? perKm}) =>
    CostBook(items: {for (final e in costs.entries) e.key: _cost(e.key, e.value)}, gas: gas, gasPerKm: perKm);

final _week = SalesPeriod.containing(SalesRange.semana, DateTime(2026, 11, 25));

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('calculadora de receta', () {
    test('compras en kg y usas en g', () {
      const i = Ingredient(name: 'Mantequilla', buyQty: 1, buyUnit: CostUnit.kg, buyPrice: 180, useQty: 250);
      expect(i.cost, closeTo(45, 0.001));
    });

    test('litros, mililitros y piezas', () {
      const leche = Ingredient(
        buyQty: 1,
        buyUnit: CostUnit.l,
        buyPrice: 28,
        useQty: 500,
        useUnit: CostUnit.ml,
      );
      expect(leche.cost, closeTo(14, 0.001));
      const huevo = Ingredient(
        buyQty: 30,
        buyUnit: CostUnit.pza,
        buyPrice: 90,
        useQty: 4,
        useUnit: CostUnit.pza,
      );
      expect(huevo.cost, closeTo(12, 0.001));
    });

    test('unidades que no se pueden convertir no dan costo', () {
      const raro = Ingredient(
        buyQty: 1,
        buyUnit: CostUnit.kg,
        buyPrice: 50,
        useQty: 2,
        useUnit: CostUnit.pza,
      );
      expect(raro.cost, isNull);
      // Al cambiar a otra familia, lo que usas se acomoda solo.
      expect(raro.copyWith(buyUnit: CostUnit.l).useUnit, CostUnit.ml);
    });

    test('costo por pieza de una tanda', () {
      const r = Recipe(
        pieces: 24,
        ingredients: [
          Ingredient(name: 'Harina', buyQty: 1, buyUnit: CostUnit.kg, buyPrice: 30, useQty: 1000),
          Ingredient(name: 'Mantequilla', buyQty: 1, buyUnit: CostUnit.kg, buyPrice: 180, useQty: 500),
          Ingredient(
            name: 'Bolsa',
            buyQty: 100,
            buyUnit: CostUnit.pza,
            buyPrice: 80,
            useQty: 24,
            useUnit: CostUnit.pza,
          ),
        ],
      );
      // 30 + 90 + 19.20 = 139.20 / 24 = 5.80
      expect(r.batchCost, closeTo(139.2, 0.001));
      expect(r.perPiece, closeTo(5.8, 0.001));
      expect(const Recipe(pieces: 0, ingredients: []).perPiece, isNull);
    });

    test('la receta se guarda y se lee igual', () {
      const r = Recipe(
        pieces: 12,
        ingredients: [
          Ingredient(
            name: 'Leche',
            buyQty: 1,
            buyUnit: CostUnit.l,
            buyPrice: 28,
            useQty: 250,
            useUnit: CostUnit.ml,
          ),
        ],
      );
      final back = Recipe.fromMap(r.toMap())!;
      expect(back.pieces, 12);
      expect(back.ingredients.single.name, 'Leche');
      expect(back.ingredients.single.useUnit, CostUnit.ml);
      expect(back.perPiece, closeTo(7 / 12, 0.0001));
    });
  });

  group('historial de costos', () {
    test('lo vendido antes del primer costo usa ese primer costo', () {
      final c = _cost(_choc, 9, from: '2026-12-05');
      expect(c.costOn('2026-11-20'), 9);
      expect(c.costOn('2026-12-10'), 9);
    });

    test('cambiar el costo cuenta desde hoy; lo de antes se queda', () {
      final c = _cost(_choc, 9, from: '2026-11-01').withCost(11, today: '2026-12-05');
      expect(c.history.length, 2);
      expect(c.costOn('2026-12-04'), 9);
      expect(c.costOn('2026-12-05'), 11);
      expect(c.costOn('2026-12-05-2'), 11);
      expect(c.current, 11);
      expect(c.previous!.cost, 9);
    });

    test('dos cambios el mismo día dejan solo el último', () {
      final c = _cost(_choc, 9).withCost(11, today: '2026-12-05').withCost(10, today: '2026-12-05');
      expect(c.history.map((e) => e.cost), [9, 10]);
    });

    test('"Para todo" borra el historial', () {
      final c = _cost(_choc, 9).withCost(12, today: '2026-12-05', everything: true);
      expect(c.history.length, 1);
      expect(c.costOn('2026-10-01'), 12);
    });

    test('se lee del documento, con la gasolina prendida si no dice nada', () {
      final b = CostBook.fromMap({
        'items': {
          _choc: {
            'nombre': 'Chocolatín',
            'historial': [
              {'desde': '2026-12-05', 'costo': 11},
              {'desde': '2026-11-01', 'costo': 9},
            ],
          },
          'roto': 'no es mapa',
        },
      });
      expect(b.items.keys, [_choc]);
      expect(b.costOf(_choc, '2026-11-15'), 9);
      expect(b.costOf(_choc, '2026-12-06'), 11);
      expect(b.costOf(_dona, '2026-12-06'), isNull);
      expect(b.gas, isTrue);
      expect(b.gasPriceFor(const AppConfig(shipping: ShippingRules(pricePerKm: 4))), 4);
      expect(CostBook.fromMap(null).isEmpty, isTrue);
      final saved = ItemCost.fromMap(_choc, b[_choc]!.toMap());
      expect(saved.history.map((e) => e.from), ['2026-11-01', '2026-12-05']);
    });

    test('números escritos a mano', () {
      expect(parseMoney('9.50'), 9.5);
      expect(parseMoney('9,5'), 9.5);
      expect(parseMoney(r'$ 12'), 12);
      expect(parseMoney('1,250.50'), 1250.5);
      expect(parseMoney(''), isNull);
      expect(parseMoney('abc'), isNull);
      expect(moneyCents(9.5), r'$9.50');
      expect(moneyCents(12), r'$12');
      expect(moneyCents(1250.5), r'$1,250.50');
      expect(moneyCents(-3.2), r'-$3.20');
    });
  });

  group('ganancia real', () {
    test('lo vendido menos los insumos, también de las regaladas y el café', () {
      final orders = [
        _o('2026-11-24', fee: 10), // 2 × 35 + 10 = 80
        _o(
          '2026-11-26',
          items: const [
            OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 3),
            OrderItem(productId: _choc, name: 'Chocolatín', price: 0, qty: 1, gift: 'lealtad'),
            OrderItem(productId: _dona, name: 'Dona', price: 20, qty: 2),
          ],
        ), // 105 + 40 = 145
        _o('2026-11-27', status: OrderStatus.confirmado), // no cuenta: no se entregó
        _o('2026-11-28', status: OrderStatus.cancelado),
        _o('2026-12-02'), // otra semana
      ];
      final sales = [
        const MarketSale(
          id: 'v1',
          marketId: 'm',
          date: '2026-11-28',
          items: [
            OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 1),
            OrderItem(productId: 'extra-cafe', name: 'Café', price: 25, qty: 2),
          ],
          total: 85,
        ),
        const MarketSale(
          id: 'v2',
          marketId: 'm',
          date: '2026-11-28',
          items: [OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 5)],
          total: 175,
          cancelled: true,
        ),
      ];
      final costs = _book({_choc: 9, 'extra-cafe': 8.5});
      final p = ProfitStats.compute(period: _week, orders: orders, sales: sales, costs: costs);
      final s = SalesStats.compute(period: _week, orders: orders, sales: sales, now: _now);
      expect(p.sales, s.total);
      expect(p.sales, 80 + 145 + 85);
      // Chocolatín: 2 + 3 + 1 regalado + 1 del mercadito = 7 × 9 = 63; café 2 × 8.5 = 17.
      expect(p.ingredients, closeTo(80, 0.001));
      expect(p.giftIngredients, 9);
      expect(p.giftPieces, 1);
      expect(p.profit, closeTo(310 - 80, 0.001));
      expect(p.margin, closeTo(230 / 310, 0.0001));
      // La dona no tiene costo: se avisa y no se resta.
      expect(p.missing, {'Dona': 2});
      final choc = p.products.firstWhere((x) => x.id == _choc);
      expect(choc.pieces, 7);
      expect(choc.gifts, 1);
      expect(choc.money, 35 * 6);
      expect(choc.cost, 63);
      expect(choc.profitPerPiece, closeTo((210 - 63) / 7, 0.001));
      final cafe = p.products.firstWhere((x) => x.id == 'extra-cafe');
      expect(cafe.extra, isTrue);
      expect(p.products.last.known, isFalse, reason: 'los que no tienen costo van al final');
    });

    test('cada venta usa el costo que tenía ese día', () {
      final costs = CostBook(items: {_choc: _cost(_choc, 9).withCost(12, today: '2026-11-26')}, gas: false);
      final p = ProfitStats.compute(
        period: _week,
        orders: [_o('2026-11-24'), _o('2026-11-27')],
        costs: costs,
      );
      expect(p.ingredients, 2 * 9 + 2 * 12);
    });

    test('la gasolina sale de la ruta de cada reparto', () {
      // Punto de salida y dos casas en línea, ida y vuelta.
      const cfg = AppConfig(
        baseLat: 25.65,
        baseLng: -100.30,
        routeReturn: true,
        shipping: ShippingRules(pricePerKm: 4, roadFactor: 1.3),
      );
      final orders = [
        _o('2026-11-24', id: 'a', lat: 25.66, lng: -100.30),
        _o('2026-11-24', id: 'b', lat: 25.67, lng: -100.30, slot: '09:00'),
        _o('2026-11-26', id: 'c', lat: 25.66, lng: -100.30),
        _o('2026-11-26', id: 'd'), // sin ubicación: no mueve la ruta
      ];
      final m1 = distanceMeters(25.65, -100.30, 25.67, -100.30) * 2;
      final m2 = distanceMeters(25.65, -100.30, 25.66, -100.30) * 2;
      final km = (m1 + m2) / 1000 * 1.3;
      final on = ProfitStats.compute(
        period: _week,
        orders: orders,
        costs: _book({_choc: 9}, gas: true),
        cfg: cfg,
      );
      expect(on.routes, 2);
      expect(on.gasKm, closeTo(km, 0.01));
      expect(on.gas, closeTo(km * 4, 0.05));
      final cheaper = ProfitStats.compute(
        period: _week,
        orders: orders,
        costs: _book({_choc: 9}, gas: true, perKm: 3),
        cfg: cfg,
      );
      expect(cheaper.gas, closeTo(km * 3, 0.05));
      final off = ProfitStats.compute(period: _week, orders: orders, costs: _book({_choc: 9}), cfg: cfg);
      expect(off.gas, 0);
      expect(on.profit, closeTo(off.profit - on.gas, 0.001));
    });
  });

  group('pantalla', () {
    final orders = [
      for (var d = 0; d < 5; d++)
        _o(
          '2026-11-${23 + d}',
          items: [
            OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 2 + d),
            const OrderItem(productId: _dona, name: 'Dona', price: 20, qty: 2),
          ],
          lat: 25.66 + d / 100,
          lng: -100.3,
        ),
    ];
    const cfg = AppConfig(baseLat: 25.65, baseLng: -100.30);

    Future<void> pump(WidgetTester t, Widget body, {double width = 360}) async {
      t.view.physicalSize = Size(width * 3, 2600 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildPanTheme(),
          home: Scaffold(body: body),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('sin costos: invita a ponerlos', (t) async {
      await pump(
        t,
        SalesBody(period: _week, orders: orders, costs: const CostBook(), config: cfg, now: _now),
      );
      expect(t.takeException(), isNull);
      expect(find.text('Saca tu ganancia real'), findsOneWidget);
      expect(find.text('Ganancia real'), findsNothing);
    });

    testWidgets('con costos: ganancia, gasolina y lo que deja cada pan, en un celular angosto', (t) async {
      await pump(
        t,
        SalesBody(
          period: _week,
          orders: orders,
          costs: _book({_choc: 9, _dona: 6}, gas: true),
          config: cfg,
          now: _now,
        ),
        width: 320,
      );
      expect(t.takeException(), isNull);
      expect(find.text('Ganancia real'), findsOneWidget);
      expect(find.text('Te quedó'), findsOneWidget);
      expect(find.textContaining('Gasolina aprox.'), findsOneWidget);
      expect(find.text('Lo que te deja cada pan'), findsOneWidget);
      expect(find.textContaining('el que más te deja'), findsOneWidget);
    });

    testWidgets('pan sin costo: se avisa', (t) async {
      await pump(
        t,
        SalesBody(period: _week, orders: orders, costs: _book({_choc: 9}), config: cfg, now: _now),
      );
      expect(find.textContaining('Sin costo: Dona (10)'), findsOneWidget);
    });

    testWidgets('lista de costos y la calculadora de receta', (t) async {
      await pump(
        t,
        CostsBody(
          products: const [
            Product(id: _choc, name: 'Chocolatín', price: 35),
            Product(id: _dona, name: 'Dona', price: 20),
          ],
          extras: const [MarketExtra(id: 'extra-cafe', name: 'Café', price: 25)],
          costs: _book({_choc: 9}),
          now: _now,
        ),
        width: 320,
      );
      expect(t.takeException(), isNull);
      expect(find.text(r'Cuesta $9'), findsOneWidget);
      expect(find.text(r'Te deja $26'), findsOneWidget);
      expect(find.text('Poner costo'), findsNWidgets(2));
      expect(find.text('Tienen costo 1 de 2 panes.'), findsOneWidget);

      await pump(t, CostEditor(id: _dona, name: 'Dona', price: 20, now: _now, openRecipe: true), width: 320);
      expect(t.takeException(), isNull);
      final fields = find.byType(TextField);
      // 0 = costo, 1 = piezas de la tanda, 2 = nombre, 3 = compras, 4 = precio, 5 = usas.
      await t.enterText(fields.at(1), '20');
      await t.enterText(fields.at(2), 'Harina');
      await t.enterText(fields.at(3), '1');
      await t.enterText(fields.at(4), '30');
      await t.enterText(fields.at(5), '500');
      await t.pumpAndSettle();
      // 1 kg a $30, usas 500 g = $15 ÷ 20 = $0.75 por pieza.
      expect(find.text(r'$15'), findsOneWidget);
      expect(find.textContaining(r'= $0.75 por pieza'), findsOneWidget);
      expect((t.widget<TextField>(fields.at(0))).controller!.text, '0.75');
      expect(find.textContaining(r'Te deja $19.25 por pieza'), findsOneWidget);
    });
  });
}
