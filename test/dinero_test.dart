import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/costs.dart';
import 'package:panaderoso_pedidos/logic/insumos.dart';
import 'package:panaderoso_pedidos/logic/inventory.dart';
import 'package:panaderoso_pedidos/logic/money.dart';
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/owner/money_editor.dart';
import 'package:panaderoso_pedidos/ui/owner/money_page.dart';
import 'package:panaderoso_pedidos/ui/owner/purchases_page.dart';
import 'package:panaderoso_pedidos/ui/owner/settings_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/ui/widgets.dart';

// Todos los datos son inventados.

/// Viernes 25 de diciembre de 2026.
final _now = DateTime(2026, 12, 25, 18);
const _hoy = '2026-12-25';
final _mes = SalesPeriod.containing(SalesRange.mes, _now);

Movement _m(
  String concept,
  double amount, {
  MoneyKind kind = MoneyKind.gasto,
  MoneyScope scope = MoneyScope.personal,
  String category = 'Comida',
  String date = _hoy,
  int at = 1,
}) => Movement(
  id: '$concept-$at',
  kind: kind,
  scope: scope,
  amount: amount,
  concept: concept,
  category: category,
  date: date,
  at: at,
);

final _book = SupplyBook(
  supplies: const [
    Supply(id: 'harina', name: 'Harina de trigo', packSize: 10000),
    Supply(id: 'margarina', name: 'Margarina para hojaldre'),
    Supply(id: 'margarina-2', name: 'Margarina'),
    Supply(id: 'bolsas', name: 'Bolsas de papel', unit: CostUnit.pza, packSize: 100),
  ],
  purchases: const [
    Purchase(id: 'c1', supplyId: 'harina', date: _hoy, at: 5, packs: 2, packSize: 10000, total: 450),
    Purchase(id: 'c2', supplyId: 'margarina', date: '2026-12-20', at: 2, packs: 1, packSize: 1000, total: 90),
    Purchase(id: 'c3', supplyId: 'harina', date: '2026-11-30', at: 1, packs: 1, packSize: 10000, total: 200),
  ],
);

BakeryOrder _o(
  String id,
  double price, {
  String date = _hoy,
  OrderStatus status = OrderStatus.entregado,
  PaymentMethod pay = PaymentMethod.efectivo,
  bool paid = true,
  double credit = 0,
}) => BakeryOrder(
  id: id,
  customerId: id,
  customerName: 'Cliente $id',
  phone: '',
  address: '',
  items: [OrderItem(productId: 'choc', name: 'Chocolatín', price: price, qty: 1)],
  deliveryDate: date,
  slot: '08:00',
  paymentMethod: pay,
  cashCollected: paid && pay == PaymentMethod.efectivo,
  paymentVerified: paid && pay == PaymentMethod.transferencia,
  status: status,
  creditUsed: credit,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('leer el renglón', () {
    void reads(String text, String concept, double? amount) => test('"$text"', () {
      final r = readQuickNote(text);
      expect((r.concept, r.amount), (concept, amount));
    });
    reads('gasolina 500', 'gasolina', 500);
    reads('500 de gasolina', 'gasolina', 500);
    reads('gasolina 500 pesos', 'gasolina', 500);
    reads(r'$1,250.50 luz', 'luz', 1250.5);
    reads('luz 1,250', 'luz', 1250);
    reads('chicle 9,5', 'chicle', 9.5);
    reads('pago del carro 3 mil', 'pago del carro', 3000);
    reads('ahorro 3k', 'ahorro', 3000);
    reads('2 cafés 90', '2 cafés', 90);
    reads('90 de 2 cafés', '2 cafés', 90);
    reads('harina 10 kg 230', 'harina 10 kg', 230);
    reads('harina 10kg 230', 'harina 10kg', 230);
    reads(r'harina $230 10 kg', 'harina 10 kg', 230);
    reads('3k choco, 5 bolsas y 10 margarinas 1410.9', '3k choco, 5 bolsas y 10 margarinas', 1410.9);
    reads('donas 4 x 20', 'donas', 80);
    reads('4x20 donas', 'donas', 80);
    reads('harina 2 x 10 kg 604.83', 'harina 2 x 10 kg', 604.83);
    reads('vasos 2 x 50 180', 'vasos 2 x 50', 180);
    reads('tanque r32 260', 'tanque r32', 260);
    reads('tanque r32', 'tanque r32', null);
    reads('+4000 sueldo', 'sueldo', 4000);
    reads('cena', 'cena', null);
    reads('350', '', 350);
    reads('0', '', null);
    reads('', '', null);
  });

  group('adivinar qué es', () {
    test('por las palabras', () {
      expect(guessMoney('gasolina 500', const []), (
        kind: MoneyKind.gasto,
        scope: MoneyScope.personal,
        category: 'Transporte',
      ));
      expect(guessMoney('gas lp 300', const []), (
        kind: MoneyKind.gasto,
        scope: MoneyScope.panaderia,
        category: 'Servicios',
      ));
      expect(guessMoney('Charolas 800', const []).scope, MoneyScope.panaderia);
      expect(guessMoney('Sueldo 4000', const []), (
        kind: MoneyKind.ingreso,
        scope: MoneyScope.personal,
        category: 'Sueldo',
      ));
      expect(guessMoney('Vendí la bici 900', const []).kind, MoneyKind.ingreso);
      expect(guessMoney('me pagaron 900', const []).kind, MoneyKind.ingreso);
      expect(guessMoney('+200', const []).kind, MoneyKind.ingreso);
      expect(guessMoney('pago del carro 900', const []).kind, MoneyKind.gasto);
      expect(isOnlySupply('harina', _book['harina']!), isTrue);
      expect(isOnlySupply('harina y dulces', _book['harina']!), isFalse);
      expect(isOnlySupply('Súper', _book['harina']!), isFalse);
      expect(guessMoney('cosa rara 10', const []).category, otherCategory);
      expect(guessMoney('aguacate 40', const []).category, otherCategory);
      expect(guessMoney('agua 40', const []).category, 'Servicios');
      expect(guessMoney('tacos 90', const []).category, 'Comida');
      expect(guessMoney('Vendí la bici 900', const []).category, 'Venta por fuera');
      expect(guessMoney('harina 180', const []).scope, MoneyScope.personal);
      expect(guessMoney('harina 180', const [], book: _book), (
        kind: MoneyKind.gasto,
        scope: MoneyScope.panaderia,
        category: suppliesCategory,
      ));
    });

    test('aprende de lo que ya se anotó', () {
      final history = [
        _m('Gasolina', 400, category: 'Transporte', at: 1),
        _m('gasolina', 500, scope: MoneyScope.panaderia, category: 'Reparto', at: 2),
        _m('Moto de Beto', 900, kind: MoneyKind.ingreso, category: 'Venta por fuera', at: 3),
      ];
      final g = guessMoney('gasolina 620', history);
      expect((g.scope, g.category), (MoneyScope.panaderia, 'Reparto'));
      // Parecido, no igual.
      expect(guessMoney('gasolina coche 300', history).category, 'Reparto');
      // Parecido, pero era un ingreso: no lo vuelve ingreso.
      expect(guessMoney('aceite moto 150', history).kind, MoneyKind.gasto);
    });

    test('insumos que suenan a lo que se escribió', () {
      expect(suppliesLike('harina 450', _book).map((s) => s.id), ['harina']);
      expect(suppliesLike('margarinas', _book).map((s) => s.id), ['margarina', 'margarina-2']);
      expect(suppliesLike('gasolina', _book), isEmpty);
      expect(suppliesLike('', _book), isEmpty);
    });

    test('lo que más se repite, con el último monto', () {
      final f = frequentMovements([
        _m('Gasolina', 400, at: 1),
        _m('gasolina', 500, at: 9),
        _m('Cine', 100, at: 3),
        _m('Internet', 300, at: 4, date: '2026-01-05'),
        _m('Internet', 300, at: 5, date: '2026-02-05'),
      ], _now);
      expect(f.map((m) => m.amount), [500]);
    });

    test('categorías: primero las que usa, "Otros" al final', () {
      final c = sortedCategories(MoneyKind.gasto, MoneyScope.personal, [
        _m('a', 1, category: 'Gatito'),
        _m('b', 1, category: 'Gatito'),
        _m('c', 1, category: 'Hogar'),
        _m('d', 1, category: otherCategory),
        _m('d', 1, category: otherCategory),
      ]);
      expect(c.take(3), ['Gatito', 'Hogar', 'Comida']);
      expect(c.last, otherCategory);
      expect(sortedCategories(MoneyKind.gasto, MoneyScope.panaderia, const []).first, 'Transporte');
    });
  });

  group('la cuenta', () {
    MoneyStats stats([MoneyScope? scope]) => MoneyStats.compute(
      period: _mes,
      scope: scope,
      book: _book,
      movements: [
        _m('Gasolina', 500, scope: MoneyScope.panaderia, category: 'Transporte', at: 7),
        _m('Cena', 280, date: '2026-12-24'),
        _m('Sueldo', 4000, kind: MoneyKind.ingreso, category: 'Sueldo', date: '2026-12-15'),
        _m('Viejo', 99, date: '2026-11-02'),
      ],
      orders: [
        _o('a', 100),
        _o('b', 200, pay: PaymentMethod.transferencia),
        _o('c', 70, paid: false),
        // Su saldo a favor cubrió 30; falta que pague 20.
        _o('d', 50, paid: false, credit: 30),
        _o('e', 999, status: OrderStatus.confirmado),
        _o('f', 999, status: OrderStatus.cancelado),
        _o('g', 40, date: '2026-12-25-2'),
      ],
      sales: const [
        MarketSale(id: 'v1', marketId: 'm', date: '2026-12-19', items: [], total: 150),
        MarketSale(id: 'v2', marketId: 'm', date: '2026-12-19', items: [], total: 50),
        MarketSale(id: 'v3', marketId: 'm', date: '2026-12-19', items: [], total: 500, cancelled: true),
      ],
    );

    test('todo junto: cada compra cuenta una vez y el pan cobrado entra solo', () {
      final s = stats();
      // Pan: 100 + 200 + 30 + 40 = 370. Mercadito: 200. Sueldo: 4000.
      expect(s.income, 4570);
      // Gasolina 500 + cena 280 + harina 450 + margarina 90.
      expect(s.expense, 1320);
      expect(s.net, 3250);
      expect((s.unpaid, s.unpaidCount), (90, 2));
      expect(s.netOf(MoneyScope.panaderia) + s.netOf(MoneyScope.personal), s.net);
    });

    test('panadería y personal por separado', () {
      final p = stats(MoneyScope.panaderia), yo = stats(MoneyScope.personal);
      expect((p.income, p.expense), (570, 1040));
      expect((yo.income, yo.expense), (4000, 280));
      expect(yo.unpaidCount, 0);
    });

    test('lo cobrado es lo mismo que dice Ventas', () {
      final orders = [_o('a', 100), _o('c', 70, paid: false), _o('d', 50, paid: false, credit: 30)];
      final v = SalesStats.compute(period: _mes, orders: orders, now: _now);
      final d = MoneyStats.compute(period: _mes, orders: orders);
      expect(d.income, v.collected);
      expect(d.unpaid, v.unpaid);
    });

    test('por categoría y por día', () {
      final s = stats();
      expect(s.byCategory(MoneyKind.gasto).map((c) => (c.category, c.total)), [
        ('Insumos', 540),
        ('Transporte', 500),
        ('Comida', 280),
      ]);
      expect(s.days.map((d) => d.date), [
        '2026-12-25',
        '2026-12-24',
        '2026-12-20',
        '2026-12-19',
        '2026-12-15',
      ]);
      // Pan 370 − gasolina 500 − harina 450.
      expect(s.days.first.net, -580);
      expect(s.days.first.rows.last.count, 4);
    });

    test('se guarda y se lee igual', () {
      final m = _m('Cena', 280.5, scope: MoneyScope.panaderia);
      final r = Movement.fromMap(m.id, m.toMap());
      expect(r.toMap(), m.toMap());
      expect(Movement.fromMap('x', const {}).category, otherCategory);
    });
  });

  group('ticket', () {
    TicketLine line(
      String supply,
      double total, {
      double packs = 1,
      double size = 1000,
      StockCount? before,
    }) => TicketLine(
      supply: _book[supply]!,
      purchase: Purchase(
        id: '',
        supplyId: supply,
        supplyName: _book[supply]!.name,
        date: '',
        packs: packs,
        packSize: size,
        total: total,
      ),
      before: before,
    );
    ({Movement? movement, List<TicketLine> lines}) make(
      double total,
      List<TicketLine> lines, {
      String concept = 'Súper',
      Movement? current,
    }) {
      var n = 0;
      return composeTicket(
        kind: MoneyKind.gasto,
        scope: MoneyScope.personal,
        concept: concept,
        category: 'Comida',
        date: '2026-12-24',
        total: total,
        lines: lines,
        book: _book,
        at: 1000,
        newMovementId: () => 'mov',
        newPurchaseId: () => 'compra${++n}',
        current: current,
      );
    }

    test('los insumos van a compras y lo demás al gasto: suman el ticket', () {
      final t = make(820, [line('harina', 450, packs: 2, size: 10000), line('margarina', 180)]);
      expect(t.movement!.amount, 190);
      expect(t.lines.map((l) => l.purchase.id), ['compra1', 'compra2']);
      expect(t.lines.every((l) => l.purchase.date == '2026-12-24' && l.purchase.store == 'Súper'), isTrue);
      final s = MoneyStats.compute(
        period: _mes,
        movements: [t.movement!],
        book: SupplyBook(supplies: _book.supplies.values, purchases: [for (final l in t.lines) l.purchase]),
      );
      expect(s.expense, 820);
      expect((s.netOf(MoneyScope.panaderia), s.netOf(MoneyScope.personal)), (-630, -190));
    });

    test('si todo fue insumo no queda gasto aparte', () {
      final t = make(450, [line('harina', 450)], concept: 'Harina');
      expect(t.movement, isNull);
      // "Harina" no es una tienda.
      expect(t.lines.single.purchase.store, '');
    });

    test('sin insumos es un gasto normal; al corregir conserva su lugar', () {
      final t = make(99.99, const [], current: _m('Viejo', 5, at: 7));
      expect((t.movement!.id, t.movement!.at, t.movement!.amount), ('Viejo-7', 7, 99.99));
    });

    test('sube el inventario, aunque el insumo nunca se haya contado', () {
      final t = make(500, [
        line(
          'harina',
          450,
          packs: 2,
          size: 10000,
          before: const StockCount(qty: 3000, date: '', at: 0, bakedThrough: ''),
        ),
      ]);
      final l = t.lines.single;
      final inv = Inventory.compute(
        book: SupplyBook(
          supplies: [l.supply.copyWith(count: l.before)],
          purchases: [l.purchase],
        ),
        costs: const CostBook(),
        now: _now,
      );
      expect(inv['harina']!.left, 23000);
    });
  });

  group('pantallas', () {
    Future<void> pump(WidgetTester t, Widget child, {bool settle = true}) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildPanTheme(),
          // La hoja recibe el teclado directo, como en la app.
          home: Scaffold(resizeToAvoidBottomInset: false, body: child),
        ),
      );
      // El osito de "vacío" se mueve siempre: ahí no se espera a que se quede quieto.
      settle ? await t.pumpAndSettle() : await t.pump(const Duration(seconds: 2));
    }

    final movements = [
      _m('Gasolina', 500, scope: MoneyScope.panaderia, category: 'Transporte', at: 7),
      _m('Gasolina', 450, scope: MoneyScope.panaderia, category: 'Transporte', date: '2026-12-02', at: 1),
      _m('Cena', 280, date: '2026-12-24'),
      _m('Sueldo', 4000, kind: MoneyKind.ingreso, category: 'Sueldo', date: '2026-12-15'),
    ];
    Widget editor({List<Movement> history = const [], MoneyScope? scope, Movement? current}) => MoneyEditor(
      book: _book,
      costs: const CostBook(),
      history: history,
      scope: scope,
      current: current,
      now: _now,
    );
    bool selected(WidgetTester t, String label) =>
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label)).selected;

    testWidgets('Dinero: lo que quedó, en qué se va y los días', (t) async {
      MoneyScope? tapped;
      await pump(
        t,
        MoneyBody(
          period: _mes,
          movements: movements,
          book: _book,
          orders: [_o('a', 300), _o('c', 70, paid: false)],
          onScope: (s) => tapped = s,
          now: _now,
        ),
      );
      // Entró 300 + 4000; salió 500 + 450 + 280 + 450 + 90.
      expect(find.text(r'$2,530'), findsOneWidget);
      expect(find.text(r'$4,300'), findsOneWidget);
      expect(find.text(r'$1,770'), findsOneWidget);
      expect(find.textContaining('Falta cobrar 1 pedido'), findsOneWidget);
      await t.tap(find.textContaining('Personal').first);
      expect(tapped, MoneyScope.personal);
      expect(find.text('En qué se va'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Pan cobrado'), 100);
      expect(find.text('1 pedido · se anota solo'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Dinero vacío, y sin permisos publicados', (t) async {
      await pump(
        t,
        MoneyBody(period: _mes, book: SupplyBook.empty, error: 'permission-denied', now: _now),
        settle: false,
      );
      expect(find.text('Nada anotado todavía'), findsOneWidget);
      expect(find.textContaining('Falta publicar los permisos'), findsOneWidget);
    });

    testWidgets('escribir "gasolina 620" llena todo con lo de la última vez', (t) async {
      await pump(t, editor(history: movements));
      expect(find.text('Lo que más repites'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'gasolina 620');
      await t.pumpAndSettle();
      expect(find.text('Lo que más repites'), findsNothing);
      expect(find.text(r'Guardar −$620'), findsOneWidget);
      expect(selected(t, '⛽ Transporte'), isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('lo que escogió a mano no se vuelve a adivinar', (t) async {
      await pump(t, editor());
      await t.enterText(find.byType(TextField).first, 'cena 200');
      await t.pumpAndSettle();
      expect(selected(t, '🍔 Comida'), isTrue);
      await t.ensureVisible(find.text('Más…'));
      await t.tap(find.text('Más…'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.widgetWithText(ChoiceChip, '🎉 Salidas'));
      await t.tap(find.widgetWithText(ChoiceChip, '🎉 Salidas'));
      await t.enterText(find.byType(TextField).at(1), '250');
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'cena con amigos 200');
      await t.pumpAndSettle();
      expect(selected(t, '🎉 Salidas'), isTrue);
      expect(find.text(r'Guardar −$250'), findsOneWidget);
    });

    testWidgets('"sueldo 4000" es ingreso; el pan avisa que ya entra solo', (t) async {
      await pump(t, editor());
      await t.enterText(find.byType(TextField).first, 'sueldo 4000');
      await t.pumpAndSettle();
      expect(find.text(r'Guardar +$4,000'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'venta 3 panes 105');
      await t.pumpAndSettle();
      expect(find.textContaining('ya entra solo'), findsOneWidget);
    });

    testWidgets('ticket: agregar un insumo reparte el total', (t) async {
      await pump(t, editor());
      await t.enterText(find.byType(TextField).first, 'harina y dulces 520');
      await t.pumpAndSettle();
      expect(selected(t, '📦 Insumos'), isTrue);
      await t.ensureVisible(find.widgetWithText(ActionChip, 'Harina de trigo'));
      await t.tap(find.widgetWithText(ActionChip, 'Harina de trigo'));
      await t.pumpAndSettle();
      expect(find.text('Insumo del ticket'), findsOneWidget);
      expect(find.text('Hoy'), findsOneWidget); // solo la de atrás
      // El ticket trae más cosas: lo que costó la harina no viene puesto.
      expect(find.text('520.00'), findsNothing);
      await t.enterText(
        find.descendant(of: find.byType(PurchaseEditor), matching: find.byType(TextField)).at(2),
        '450',
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Agregar al ticket'));
      await t.pumpAndSettle();
      await t.tap(find.text('Agregar al ticket'));
      await t.pumpAndSettle();
      expect(find.text('Insumos de este ticket'), findsOneWidget);
      expect(find.text(r'Lo demás del ticket: $70'), findsOneWidget);
      expect(find.text('📦 Insumos'), findsNothing); // lo demás ya no es insumo
      expect(find.textContaining('Nada se cuenta doble'), findsOneWidget);
      // Un total menor que los insumos no se puede guardar.
      await t.enterText(find.byType(TextField).at(1), '300');
      await t.pumpAndSettle();
      expect(find.textContaining('Revisa el total'), findsOneWidget);
      expect(t.widget<HoneyButton>(find.byType(HoneyButton)).onPressed, isNull);
      expect(t.takeException(), isNull);
    });

    testWidgets('"harina 450" con su insumo: ya viene con lo que costó', (t) async {
      await pump(t, editor());
      await t.enterText(find.byType(TextField).first, 'harina 450');
      await t.pumpAndSettle();
      await t.ensureVisible(find.widgetWithText(ActionChip, 'Harina de trigo'));
      await t.tap(find.widgetWithText(ActionChip, 'Harina de trigo'));
      await t.pumpAndSettle();
      expect(find.text('450.00'), findsOneWidget);
      await t.ensureVisible(find.text('Agregar al ticket'));
      await t.pumpAndSettle();
      await t.tap(find.text('Agregar al ticket'));
      await t.pumpAndSettle();
      // Todo es insumo: ya no pregunta de qué es ni la categoría.
      expect(find.text('Categoría'), findsNothing);
      expect(find.text(r'Guardar −$450'), findsOneWidget);
    });

    testWidgets('con el teclado abierto se ve cómo se va a guardar', (t) async {
      await pump(t, editor());
      t.view.viewInsets = const FakeViewPadding(bottom: 280);
      await t.enterText(find.byType(TextField).first, 'gasolina 500');
      await t.pumpAndSettle();
      expect(find.text('⛽ Transporte'), findsNWidgets(2));
      expect(t.getRect(find.byType(HoneyButton)).bottom, lessThan(740 - 280));
      expect(t.takeException(), isNull);
    });

    testWidgets('corregir: trae lo que tenía y se puede quitar', (t) async {
      await pump(t, editor(current: movements.first));
      expect(find.text('Corregir'), findsOneWidget);
      expect(find.text(r'Guardar −$500'), findsOneWidget);
      expect(find.text('Quitar'), findsOneWidget);
    });

    testWidgets('Productos se abre desde Ajustes', (t) async {
      await pump(t, const ProductsCard());
      expect(find.text('Tus productos'), findsOneWidget);
    });
  });
}
