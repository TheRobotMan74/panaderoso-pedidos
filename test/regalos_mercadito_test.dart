import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/costs.dart';
import 'package:panaderoso_pedidos/logic/market.dart';
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/market/market_pos_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

// Regalar panes o venderlos a otro precio en el mercadito, para darse a conocer.

const _choco = MarketItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 5);
const _donas = MarketItem(
  productId: 'donas',
  name: 'Donas',
  price: 25,
  qty: 4,
  flavors: {'Chocolate': 2, 'Glaseado': 2},
);
const _market = Market(id: 'm1', date: '2026-11-28', place: 'Mercadito Cumbres', items: [_choco, _donas]);

final _units = marketUnits(_market);
final _c = unitKey('choco', '');
final _dChoc = unitKey('donas', 'Chocolate');
final _dGlas = unitKey('donas', 'Glaseado');

MarketSale _sale(String id, List<OrderItem> items, {bool cancelled = false}) => MarketSale(
      id: id,
      marketId: 'm1',
      date: '2026-11-28',
      items: items,
      total: items.fold(0.0, (s, i) => s + i.total),
      cancelled: cancelled,
    );

MarketTicket _ticket(Map<String, int> qty) {
  final t = MarketTicket();
  qty.forEach((k, n) {
    for (var i = 0; i < n; i++) {
      t.add(k, left: 99);
    }
  });
  return t;
}

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('La cuenta con regalos y otro precio', () {
    test('las piezas de regalo no se cobran y van en su propio renglón', () {
      final t = _ticket({_c: 3});
      t.setGifts(_c, 1);
      expect(t.gifts, 1);
      expect(t.total(_units), 70);
      expect(t.listTotal(_units), 105);
      final items = t.toItems(_units);
      expect(items, hasLength(2));
      expect(items[0].qty, 2);
      expect(items[0].price, 35);
      expect(items[0].isGift, isFalse);
      expect(items[0].listPrice, isNull);
      expect(items[1].qty, 1);
      expect(items[1].price, 0);
      expect(items[1].gift, marketGift);
      expect(items[1].listPrice, 35);
    });

    test('otro precio: se cobra a ese precio y se guarda el normal', () {
      final t = _ticket({_c: 2});
      t.setPrice(_c, 30, normal: 35);
      expect(t.total(_units), 60);
      final it = t.toItems(_units).single;
      expect(it.price, 30);
      expect(it.listPrice, 35);
      expect(it.specialPrice, isTrue);
      // Poner el precio normal lo regresa a normal.
      t.setPrice(_c, 35, normal: 35);
      expect(t.hasSpecial, isFalse);
      expect(t.toItems(_units).single.listPrice, isNull);
    });

    test('regalo y otro precio en sabores: cada sabor en su renglón correcto', () {
      final t = _ticket({_dChoc: 2, _dGlas: 1});
      t.setGifts(_dChoc, 1);
      t.setPrice(_dGlas, 20, normal: 25);
      expect(t.total(_units), 25 + 20);
      final items = t.toItems(_units);
      expect(items.map((i) => '${i.qty} ${i.price} ${i.isGift} ${i.flavors}').toList(), [
        '1 25.0 false {Chocolate: 1}',
        '1 0.0 true {Chocolate: 1}',
        '1 20.0 false {Glaseado: 1}',
      ]);
    });

    test('"Regalo" al cobrar: todo va de regalo', () {
      final t = _ticket({_c: 1, _dGlas: 2});
      t.setPrice(_c, 30, normal: 35);
      expect(t.total(_units, allGift: true), 0);
      final items = t.toItems(_units, allGift: true);
      expect(items.every((i) => i.isGift && i.price == 0), isTrue);
      expect(items.map((i) => i.listPrice), [35, 25]);
      expect(_sale('a', items).isGift, isTrue);
    });

    test('quitar piezas nunca deja más regalos que piezas; borrar limpia todo', () {
      final t = _ticket({_c: 3});
      t.setGifts(_c, 3);
      t.remove(_c);
      expect(t.qtyOf(_c), 2);
      expect(t.giftsOf(_c), 2);
      t.setGifts(_c, 9);
      expect(t.giftsOf(_c), 2);
      t.fitTo({_c: 1});
      expect(t.giftsOf(_c), 1);
      t.remove(_c);
      expect(t.isEmpty, isTrue);
      // Si se vuelve a agregar, ya no trae el regalo de antes.
      t.add(_c, left: 9);
      expect(t.giftsOf(_c), 0);
      t.setPrice(_c, 20, normal: 35);
      t.clear();
      t.add(_c, left: 9);
      expect(t.priceOf(_c), isNull);
      expect(t.hasSpecial, isFalse);
    });

    test('"Todo normal" quita regalos y precios', () {
      final t = _ticket({_c: 2, _dGlas: 1});
      t.setGifts(_c, 1);
      t.setPrice(_dGlas, 15, normal: 25);
      t.resetSpecial();
      expect(t.total(_units), 95);
      expect(t.hasSpecial, isFalse);
    });

    test('precios rápidos: el normal, \$5 y \$10 menos', () {
      expect(quickPrices(35), [35, 30, 25]);
      expect(quickPrices(10), [10, 5]);
    });
  });

  group('Lo regalado sale de lo que llevas', () {
    test('cuenta para lo que queda, igual que lo vendido', () {
      final t = _ticket({_c: 2});
      t.setGifts(_c, 1);
      final sales = [_sale('a', t.toItems(_units))];
      expect(remainingByUnit(_units, sales)[_c], 3);
    });

    test('resumen del mercadito: vendido, regalado y a otro precio', () {
      final sales = [
        _sale('a', const [
          OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 2),
          OrderItem(
              productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35),
        ]),
        _sale('b', const [
          OrderItem(productId: 'donas', name: 'Donas', price: 20, qty: 2, listPrice: 25),
        ]),
        _sale(
            'c',
            const [
              OrderItem(
                  productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35),
            ],
            cancelled: true),
      ];
      final s = MarketSummary.of(sales, markets: [_market]);
      expect(s.sales, 2);
      expect(s.pieces, 5);
      expect(s.gifts, 1);
      expect(s.sold, 4);
      expect(s.giftValue, 35);
      expect(s.discounted, 2);
      expect(s.discount, 10);
      expect(s.total, 70 + 40);
      expect(s.left, 9 - 5);
      expect(marketPromoLabel(s), '🎁 Regalaste 1 (valían \$35) · 2 a otro precio (−\$10)');
    });

    test('se guarda con "regalo" y "precioLista" y se lee igual', () {
      const gift = OrderItem(
          productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35);
      final m = gift.toSaleMap();
      expect(m['regalo'], 'mercadito');
      expect(m['precioLista'], 35);
      final back = OrderItem.fromMap(m);
      expect(back.isGift, isTrue);
      expect(back.listPrice, 35);
      // Los pedidos a domicilio no cambian: toMap no lleva esos campos.
      expect(gift.toMap().containsKey('regalo'), isFalse);
      expect(gift.toMap().containsKey('precioLista'), isFalse);
    });

    test('etiquetas de la venta', () {
      final s = _sale('a', const [
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 30, qty: 2, listPrice: 35),
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35),
      ]);
      expect(saleItemsLabel(s.items), '2 Chocolatín a \$30 c/u, 1 Chocolatín de regalo');
      expect(saleTotalLabel(s), '\$60');
      expect(s.special, isTrue);
      final g = _sale('b', const [
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35),
      ]);
      expect(saleTotalLabel(g), 'Regalo');
    });
  });

  group('Ventas y ganancia', () {
    final week = SalesPeriod.containing(SalesRange.semana, DateTime(2026, 11, 25));
    final sales = [
      _sale('a', const [
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 2),
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 0, qty: 2, gift: marketGift, listPrice: 35),
      ]),
      _sale('b', const [
        OrderItem(productId: 'choco', name: 'Chocolatín', price: 30, qty: 1, listPrice: 35),
        OrderItem(productId: 'extra-cafe', name: 'Café', price: 0, qty: 1, gift: marketGift, listPrice: 25),
      ]),
    ];

    test('Ventas separa lo regalado y lo que se dio a otro precio', () {
      final s = SalesStats.compute(
        period: week,
        orders: const [],
        sales: sales,
        markets: [_market],
        now: DateTime(2026, 11, 28, 18),
      );
      expect(s.market, 70 + 30);
      expect(s.marketGifts, 2); // el café regalado no es pan
      expect(s.marketGiftValue, 70);
      expect(s.marketDiscounted, 1);
      expect(s.marketDiscount, 5);
      expect(s.giftPieces, 2);
      // Lo regalado salió del puesto (no sobró).
      expect(s.marketSold, 5);
      final choco = s.products.firstWhere((p) => p.name == 'Chocolatín');
      expect(choco.pieces, 5);
      expect(choco.gifts, 2);
      expect(choco.money, 100);
    });

    test('Ganancia resta los insumos de lo regalado', () {
      final costs = CostBook(
        items: {
          'choco': const ItemCost(id: 'choco', name: 'Chocolatín', history: [CostEntry('2026-11-01', 9)]),
        },
        gas: false,
      );
      final p = ProfitStats.compute(period: week, orders: const [], sales: sales, costs: costs);
      expect(p.sales, 100);
      expect(p.ingredients, 5 * 9);
      expect(p.giftIngredients, 2 * 9);
      expect(p.giftPieces, 2);
      expect(p.profit, 100 - 45);
    });
  });

  group('La caja', () {
    Future<List<(List<OrderItem>, double, MarketPay, double?)>> abrirCaja(
      WidgetTester tester, {
      Size size = const Size(1280, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sold = <(List<OrderItem>, double, MarketPay, double?)>[];
      final ticket = MarketTicket();
      addTearDown(ticket.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: MarketPosView(
          market: _market,
          sales: const [],
          ticket: ticket,
          onSell: (items, total, pay, received) {
            sold.add((items, total, pay, received));
            return 'venta-${sold.length}';
          },
          onUndo: (_) {},
          onExit: () {},
        ),
      ));
      await tester.pump(const Duration(seconds: 1));
      return sold;
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('regalar un pan: Cobrar → Regalo → Listo, regalado', (tester) async {
      final sold = await abrirCaja(tester);
      await tap(tester, find.text('Chocolatín').first);
      await tap(tester, find.text('Cobrar \$35'));
      await tap(tester, find.text('Regalo'));
      expect(find.text('\$0'), findsOneWidget);
      expect(find.text('Se regala sin cobrar'), findsOneWidget);
      await tap(tester, find.text('Listo, regalado'));
      await tester.pump(const Duration(milliseconds: 400));

      final (items, total, pay, received) = sold.single;
      expect(total, 0);
      expect(received, isNull);
      expect(pay, MarketPay.efectivo);
      expect(items.single.isGift, isTrue);
      expect(items.single.listPrice, 35);
      expect(find.text('Regalo anotado 🎁'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('regalar una de dos y cobrar la otra', (tester) async {
      final sold = await abrirCaja(tester);
      await tap(tester, find.text('Chocolatín').first);
      await tap(tester, find.text('Chocolatín').first);
      await tap(tester, find.text('Cobrar \$70'));
      await tap(tester, find.text('Regalar algunas o cambiar precio'));
      expect(find.text('Regalar o cambiar precio'), findsOneWidget);
      await tap(tester, find.byTooltip('Agregar uno').last);
      expect(find.text('De regalo: 1 de 2'), findsOneWidget);
      await tap(tester, find.text('Listo').last);
      await tester.pump(const Duration(milliseconds: 400));
      // De vuelta en Cobrar: $35, precio normal $70 tachado.
      expect(find.text('Precio normal \$70'), findsOneWidget);
      await tap(tester, find.text('Listo, cobrado'));

      final (items, total, _, _) = sold.single;
      expect(total, 35);
      expect(items.map((i) => (i.qty, i.price, i.isGift)).toList(), [(1, 35.0, false), (1, 0.0, true)]);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('vender más barato con los precios rápidos', (tester) async {
      final sold = await abrirCaja(tester, size: const Size(390, 844));
      await tap(tester, find.text('Glaseado').first);
      await tap(tester, find.text('Glaseado').first);
      await tap(tester, find.text('Cobrar'));
      await tap(tester, find.text('Regalar algunas o cambiar precio'));
      await tap(tester, find.text('\$20'));
      expect(tester.takeException(), isNull);
      await tap(tester, find.text('Listo').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('\$40'), findsWidgets);
      await tap(tester, find.text('Listo, cobrado'));

      final (items, total, _, _) = sold.single;
      expect(total, 40);
      expect(items.single.price, 20);
      expect(items.single.listPrice, 25);
      expect(items.single.flavors, {'Glaseado': 2});
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('si todo quedó de regalo, se cobra como regalo', (tester) async {
      final sold = await abrirCaja(tester);
      await tap(tester, find.text('Chocolatín').first);
      await tap(tester, find.text('Cobrar \$35'));
      await tap(tester, find.text('Regalar algunas o cambiar precio'));
      await tap(tester, find.byTooltip('Agregar uno').last);
      await tap(tester, find.text('Listo').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Listo, regalado'), findsOneWidget);
      await tap(tester, find.text('Listo, regalado'));
      expect(sold.single.$2, 0);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('en la lista de ventas el regalo dice "Regalo"', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: Scaffold(
          body: MarketSaleTile(
            sale: _sale('a', const [
              OrderItem(
                  productId: 'choco', name: 'Chocolatín', price: 0, qty: 1, gift: marketGift, listPrice: 35),
            ]),
          ),
        ),
      ));
      expect(find.text('Regalo'), findsOneWidget);
      expect(find.text('🎁'), findsOneWidget);
      expect(find.text('1 Chocolatín de regalo'), findsOneWidget);
    });
  });
}
