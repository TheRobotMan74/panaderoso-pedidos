import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/market.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/market/market_pos_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/ui/widgets.dart';

// En la caja del mercadito, lo que se acaba se va hasta el fondo y lo que
// todavía hay "flota" arriba.

const _choco = MarketItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 1);
const _croissant = MarketItem(productId: 'crois', name: 'Croissant', price: 40, qty: 5);
const _donas = MarketItem(
  productId: 'donas',
  name: 'Donas',
  price: 25,
  qty: 4,
  flavors: {'Chocolate': 2, 'Glaseado': 2},
);
const _market =
    Market(id: 'm1', date: '2026-12-12', place: 'Mercadito Cumbres', items: [_choco, _croissant, _donas]);

final _c = unitKey('choco', '');
final _cr = unitKey('crois', '');
final _dG = unitKey('donas', 'Glaseado');
final _dC = unitKey('donas', 'Chocolate');

const _vendeChoco = OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 1);

MarketSale _sale(String id, List<OrderItem> items, {bool cancelled = false}) => MarketSale(
      id: id,
      marketId: 'm1',
      date: '2026-12-12',
      items: items,
      total: items.fold(0.0, (s, i) => s + i.total),
      cancelled: cancelled,
    );

void main() {
  group('Agotados al fondo: lógica', () {
    final units = marketUnits(_market);

    test('sin agotados, el orden del mercadito', () {
      final r = remainingByUnit(units, const []);
      expect(soldOutLast(units, r).map((u) => u.key), [_c, _cr, _dG, _dC]);
    });

    test('lo agotado se va al fondo y lo demás no se mueve', () {
      final r = remainingByUnit(units, [
        _sale('a', const [_vendeChoco])
      ]);
      expect(soldOutLast(units, r).map((u) => u.key), [_cr, _dG, _dC, _c]);
    });

    test('varios agotados: también en el orden del mercadito', () {
      final r = remainingByUnit(units, [
        _sale('a', const [
          _vendeChoco,
          OrderItem(productId: 'donas', name: 'Donas', price: 25, qty: 2, flavors: {'Glaseado': 2}),
        ]),
      ]);
      expect(soldOutLast(units, r).map((u) => u.key), [_cr, _dC, _c, _dG]);
    });

    test('si la venta se cancela, vuelve a su lugar', () {
      final r = remainingByUnit(units, [
        _sale('a', const [_vendeChoco], cancelled: true)
      ]);
      expect(soldOutLast(units, r).map((u) => u.key), [_c, _cr, _dG, _dC]);
    });
  });

  group('Agotados al fondo: la caja', () {
    /// Deja correr el tiempo cuadro por cuadro (como en la tablet).
    Future<void> esperar(WidgetTester tester, int ms) async {
      for (var t = 0; t < ms; t += 20) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    /// Espera a que terminen de aparecer los panes.
    Future<void> entrar(WidgetTester tester) => esperar(tester, 1500);

    /// Abre la caja. Las ventas se guardan "al momento", como Firestore en la tablet.
    Future<List<MarketSale>> abrirCaja(
      WidgetTester tester, {
      List<MarketSale> sales = const [],
      Size size = const Size(1280, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ticket = MarketTicket();
      addTearDown(ticket.dispose);
      final list = [...sales];
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: StatefulBuilder(
          builder: (context, setState) => MarketPosView(
            market: _market,
            sales: [...list],
            ticket: ticket,
            onSell: (items, total, pay, received) {
              final id = 'venta-${list.length + 1}';
              setState(() => list.add(_sale(id, items)));
              return id;
            },
            onUndo: (id) => setState(() {
              final i = list.indexWhere((s) => s.id == id);
              list[i] = _sale(id, list[i].items, cancelled: true);
            }),
            onExit: () {},
          ),
        ),
      ));
      await entrar(tester);
      return list;
    }

    /// Los panes como se ven: de izquierda a derecha y de arriba a abajo.
    List<String> comoSeVen(WidgetTester tester) {
      final tiles = [
        for (final e in find.byType(UnitTile).evaluate())
          ((e.widget as UnitTile).unit.key, tester.getRect(find.byWidget(e.widget)).center),
      ];
      tiles.sort((a, b) {
        final dy = a.$2.dy - b.$2.dy;
        if (dy.abs() > 1) return dy.sign.toInt();
        return a.$2.dx.compareTo(b.$2.dx);
      });
      return [for (final t in tiles) t.$1];
    }

    /// El "estado" de cada pan: si cambia, el pan se volvió a armar (y parpadea).
    Map<String, State> estados(WidgetTester tester) => {
          for (final k in [_c, _cr, _dG, _dC])
            k: tester.state(find.ancestor(
                of: find.byWidgetPredicate((w) => w is UnitTile && w.unit.key == k),
                matching: find.byType(FadeSlideIn))),
        };

    Rect lugarDe(WidgetTester tester, String key) =>
        tester.getRect(find.byWidgetPredicate((w) => w is UnitTile && w.unit.key == key));

    testWidgets('al abrir con algo agotado, ya está hasta el fondo', (tester) async {
      await abrirCaja(tester, sales: [
        _sale('a', const [_vendeChoco])
      ]);
      expect(comoSeVen(tester), [_cr, _dG, _dC, _c]);
      expect(find.text('Agotado'), findsWidgets);
    });

    testWidgets('celular: también abajo de todo', (tester) async {
      await abrirCaja(tester, size: const Size(400, 860), sales: [
        _sale('a', const [_vendeChoco])
      ]);
      expect(comoSeVen(tester), [_cr, _dG, _dC, _c]);
      // Dos por renglón: el chocolatín queda en el último.
      expect(lugarDe(tester, _c).top, greaterThan(lugarDe(tester, _cr).top));
    });

    testWidgets('vender lo último: se queda quieto con el ¡Gracias! y luego se va al fondo deslizándose',
        (tester) async {
      await abrirCaja(tester);
      expect(comoSeVen(tester), [_c, _cr, _dG, _dC]);
      final antes = lugarDe(tester, _c);

      final quieto = estados(tester);
      await tester.tap(find.text('Chocolatín').first);
      await esperar(tester, 400);
      // Mientras está en la cuenta no se mueve (todavía hay que poder quitarlo).
      expect(lugarDe(tester, _c), antes);
      await tester.tap(find.text('Cobrar \$35'));
      await esperar(tester, 600);
      await tester.tap(find.text('Listo, cobrado'));
      await esperar(tester, 800);
      expect(find.text('¡Gracias!'), findsOneWidget);
      // Detrás del ¡Gracias! no se movió nada.
      expect(lugarDe(tester, _c), antes);

      await esperar(tester, 2000);
      expect(find.text('¡Gracias!'), findsOneWidget);
      expect(lugarDe(tester, _c), antes);

      // Se quita el ¡Gracias! solo (a los 3.2 s); un momentito después empieza a bajar…
      await esperar(tester, 1000);
      expect(find.text('¡Gracias!'), findsNothing);
      final aMedias = lugarDe(tester, _c);
      expect(aMedias.center, isNot(antes.center));
      // Ningún pan se vuelve a armar mientras se mueven (no parpadean).
      expect(estados(tester), quieto);
      // …y termina hasta el fondo.
      await esperar(tester, 1000);
      expect(comoSeVen(tester), [_cr, _dG, _dC, _c]);
      expect(lugarDe(tester, _c).center, isNot(aMedias.center));
      expect(estados(tester), quieto);
      await esperar(tester, 1000);
    });

    testWidgets('deshacer la venta: no se mueve nada', (tester) async {
      await abrirCaja(tester);
      final antes = lugarDe(tester, _c);
      await tester.tap(find.text('Chocolatín').first);
      await esperar(tester, 400);
      await tester.tap(find.text('Cobrar \$35'));
      await esperar(tester, 600);
      await tester.tap(find.text('Listo, cobrado'));
      await esperar(tester, 800);
      await tester.tap(find.text('Deshacer venta'));
      await esperar(tester, 2000);
      expect(comoSeVen(tester), [_c, _cr, _dG, _dC]);
      expect(lugarDe(tester, _c), antes);
      expect(find.text('Agotado'), findsNothing);
      await esperar(tester, 4000);
    });

    testWidgets('si cancelan la venta desde el panel, el pan vuelve a subir', (tester) async {
      final ticket = MarketTicket();
      addTearDown(ticket.dispose);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var cancelada = false;
      late StateSetter set;
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home: StatefulBuilder(builder: (context, setState) {
          set = setState;
          return MarketPosView(
            market: _market,
            sales: [
              _sale('a', const [_vendeChoco], cancelled: cancelada)
            ],
            ticket: ticket,
            onSell: (_, _, _, _) => 'x',
            onUndo: (_) {},
            onExit: () {},
          );
        }),
      ));
      await entrar(tester);
      expect(comoSeVen(tester), [_cr, _dG, _dC, _c]);
      final abajo = lugarDe(tester, _c);

      set(() => cancelada = true);
      await tester.pump();
      await esperar(tester, 350);
      // Va subiendo: ya salió de su lugar pero todavía no llega.
      final aMedias = lugarDe(tester, _c);
      expect(aMedias.left, lessThan(abajo.left));
      await esperar(tester, 1000);
      expect(comoSeVen(tester), [_c, _cr, _dG, _dC]);
      expect(lugarDe(tester, _c).left, lessThan(aMedias.left));
      expect(find.text('Agotado'), findsNothing);
    });

    testWidgets('sin animaciones (accesibilidad): se acomoda de una vez', (tester) async {
      final ticket = MarketTicket();
      addTearDown(ticket.dispose);
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var sales = <MarketSale>[];
      late StateSetter set;
      await tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: StatefulBuilder(builder: (context, setState) {
          set = setState;
          return MarketPosView(
            market: _market,
            sales: sales,
            ticket: ticket,
            onSell: (_, _, _, _) => 'x',
            onUndo: (_) {},
            onExit: () {},
          );
        }),
      ));
      await entrar(tester);
      set(() => sales = [
            _sale('a', const [_vendeChoco])
          ]);
      await tester.pump();
      await tester.pump();
      expect(comoSeVen(tester), [_cr, _dG, _dC, _c]);
    });
  });
}
