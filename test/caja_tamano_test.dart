import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/market.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/market/caja_size.dart';
import 'package:panaderoso_pedidos/ui/market/market_pos_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/ui/widgets.dart';

const _items = [
  MarketItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 10),
  MarketItem(productId: 'cjq', name: 'Croissant jamón y queso', price: 45, qty: 10),
  MarketItem(productId: 'pizza', name: 'Croissant de pizza', price: 45, qty: 10),
  MarketItem(productId: 'oreja', name: 'Orejas', price: 20, qty: 10),
  MarketItem(productId: 'extra-cafe', name: 'Café', price: 25, qty: 16),
];
const _market = Market(id: 'm1', date: '2026-12-02', place: 'Mercadito Cumbres', items: _items);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(CajaSize.resetForTest);
  tearDown(CajaSize.resetForTest);

  Future<List<double>> abrirCaja(WidgetTester tester, {Size size = const Size(1280, 800)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Como MarketPosPage: la caja usa todo el ancho (sin el marco de la compu).
    WideFrame.fullWidth.value = 1;
    addTearDown(() => WideFrame.fullWidth.value = 0);
    final sold = <double>[];
    final ticket = MarketTicket();
    addTearDown(ticket.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      // Igual que la app: el marco (y el tamaño de "toda la pantalla") va arriba de todo.
      builder: (context, child) => WideFrame(child: child ?? const SizedBox()),
      home: MarketPosView(
        market: _market,
        sales: const [],
        ticket: ticket,
        onSell: (items, total, pay, received) {
          sold.add(total);
          return 'venta-${sold.length}';
        },
        onUndo: (_) {},
        onExit: () {},
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    return sold;
  }

  /// Cuántos panes caben en el primer renglón.
  int porRenglon(WidgetTester tester) {
    final tops = find.byType(UnitTile).evaluate().map((e) => tester.getRect(find.byWidget(e.widget)).top);
    final first = tops.first;
    return tops.where((t) => (t - first).abs() < 1).length;
  }

  testWidgets('panes más chicos: caben más por renglón y se siguen pudiendo tocar', (tester) async {
    await abrirCaja(tester);
    final antes = porRenglon(tester);
    final anchoAntes = tester.getRect(find.byType(UnitTile).first).width;

    CajaSize.setPanes(0.6);
    await tester.pump(const Duration(seconds: 1));
    expect(porRenglon(tester), greaterThan(antes));
    expect(tester.getRect(find.byType(UnitTile).first).width, lessThan(anchoAntes * 0.8));

    await tester.tap(find.text('Orejas'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Cobrar \$20'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toda la pantalla al 80 %: la caja cree que es más grande y los toques siguen bien',
      (tester) async {
    await abrirCaja(tester);
    CajaSize.setTodo(0.8);
    CajaSize.hold();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(WideFrame.zoom.value, 0.8);
    final mq = MediaQuery.of(tester.element(find.byType(MarketPosView)));
    expect(mq.size, const Size(1600, 1000));

    // Lo que se ve sigue ocupando la pantalla de verdad.
    final cobrar = tester.getRect(find.text('Cobrar'));
    expect(cobrar.right, lessThanOrEqualTo(1280));
    expect(cobrar.bottom, lessThanOrEqualTo(800));

    await tester.tap(find.text('Chocolatín'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Café'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Cobrar \$60'), findsOneWidget);

    // Al salir de la caja el resto de la app regresa a normal.
    CajaSize.release();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(WideFrame.zoom.value, 1);
    expect(MediaQuery.of(tester.element(find.byType(MarketPosView))).size, const Size(1280, 800));
    expect(tester.takeException(), isNull);
  });

  testWidgets('se cambia desde ⋮ → Tamaño de la pantalla', (tester) async {
    await abrirCaja(tester);
    CajaSize.hold();
    await tester.tap(find.byTooltip('Más'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Tamaño de la pantalla'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tamaño de la caja'), findsOneWidget);

    await tester.tap(find.byTooltip('Panes más chico'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Panes más chico'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(CajaSize.panes.value, 0.9);
    expect(find.text('90 %'), findsOneWidget);

    await tester.tap(find.byTooltip('Toda la pantalla más chico'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(CajaSize.todo.value, 0.95);
    expect(WideFrame.zoom.value, 0.95);

    await tester.tap(find.text('Volver a normal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(CajaSize.panes.value, 1);
    expect(WideFrame.zoom.value, 1);
    CajaSize.release();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('en el celular también se acomoda', (tester) async {
    await abrirCaja(tester, size: const Size(390, 800));
    CajaSize.setPanes(0.7);
    CajaSize.setTodo(0.85);
    CajaSize.hold();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(porRenglon(tester), greaterThanOrEqualTo(2));
    await tester.tap(find.text('Café'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Tu cuenta · 1 pieza'), findsOneWidget);
    CajaSize.release();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('los valores se quedan dentro del rango y en pasos de 5 %', () {
    CajaSize.setPanes(0.1);
    expect(CajaSize.panes.value, CajaSize.panesMin);
    CajaSize.setPanes(0.83);
    expect(CajaSize.panes.value, 0.85);
    CajaSize.setTodo(9);
    expect(CajaSize.todo.value, CajaSize.todoMax);
    expect(CajaSize.percent(0.85), '85 %');
  });
}
