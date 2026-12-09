import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/shipping.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/delivery_limit_notice.dart';
import 'package:panaderoso_pedidos/ui/owner/settings_page.dart' show ShippingExamples;
import 'package:panaderoso_pedidos/ui/theme.dart';

Widget _app(Widget child) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

OrderItem _item(String id, String name, int qty, {String? gift}) =>
    OrderItem(productId: id, name: name, price: gift == null ? 40 : 0, qty: qty, gift: gift);

OrderItem _choco(int n) => _item('choco', 'Chocolatín', n);
OrderItem _jyq(int n) => _item('jyq', 'Croissant jamón y queso', n);
OrderItem _donas(int n) => _item('donas', 'Donas', n);
OrderItem _mantecadas(int n) => _item('mant', 'Mantecadas', n);

Product _product(String id, String name) => Product(id: id, name: name, description: '', price: 40);

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  const base = ShippingRules(enabled: true, pricePerKm: 4);

  group('solo chocolatín y croissants cuentan para el envío', () {
    test('2 chocolatines + 4 donas = 2 piezas', () {
      expect(base.countedPieces([_choco(2), _donas(4)]), 2);
      expect(base.countedPieces([_choco(2), _jyq(4), _mantecadas(3)]), 6);
      expect(base.notCountedNames([_choco(2), _donas(4), _mantecadas(1)]), ['Donas', 'Mantecadas']);
    });

    test('los regalados no cuentan', () {
      expect(base.countedPieces([_choco(5), _item('choco', 'Chocolatín', 1, gift: 'lealtad')]), 5);
    });

    test('el envío se cobra con las que cuentan', () {
      // A 10 km: 1 pieza $40, de 2 a 5 el 25% ($10), desde 6 gratis.
      final con2y4 = [_choco(2), _donas(4)];
      expect(base.feeFor(km: 10, pieces: base.countedPieces(con2y4)), 10);
      expect(base.feeFor(km: 10, pieces: base.countedPieces([_choco(6)])), 0);
      // Puras donas: 0 piezas que cuentan = paga como 1 pieza.
      expect(base.feeFor(km: 10, pieces: base.countedPieces([_donas(6)])), 40);
    });

    test('el dueño elige otros panes en Ajustes', () {
      final r = base.withCountedProducts(['choco', 'donas']);
      expect(r.countedPieces([_choco(2), _donas(4), _jyq(1)]), 6);
      expect(r.notCountedNames([_jyq(1)]), ['Croissant jamón y queso']);
      final back = ShippingRules.fromMap(r.toMap());
      expect(back.countProductIds, ['choco', 'donas']);
      // Vacío = lo normal.
      expect(ShippingRules.fromMap(base.toMap()).countProductIds, isEmpty);
    });

    test('cómo se le dice al cliente', () {
      final products = [_product('choco', 'Chocolatín'), _product('donas', 'Donas')];
      expect(base.countedWhat(products), 'chocolatín y croissants');
      expect(base.countedWhat(products, or: true), 'chocolatín o croissant');
      expect(base.allCount(products), isFalse);
      expect(base.withCountedProducts(['choco', 'donas']).allCount(products), isTrue);
      expect(notCountedPhrase(['Donas']), 'Donas no cuentan');
      expect(notCountedPhrase(['Cheesecake']), 'Cheesecake no cuenta');
      expect(notCountedPhrase(['Donas', 'Mantecadas']), 'Donas y Mantecadas no cuentan');
    });

    test('el pedido mínimo lejos también cuenta solo esas', () {
      final r = base.withLimits(minPiecesFromKm: 10, minPieces: 6);
      final l = r.limitForItems(km: 12, items: [_choco(2), _donas(6)]);
      expect(l, isA<TooFew>());
      expect((l as TooFew).missing, 4);
      expect(
          l.message,
          'Tu dirección queda a ≈ 12 km. Desde 10 km, el pedido mínimo es de 6 piezas. '
          'Te faltan 4. Donas no cuentan para el mínimo.');
      expect(r.limitForItems(km: 12, items: [_choco(3), _jyq(3), _donas(2)]), isNull);
    });
  });

  group('cobro extra para los que viven lejos', () {
    // Recomendado: desde 6 km (≈ 15 min), $10 por km de más; desde 12 piezas, la mitad.
    final lejos = base.withFarCharge(fromKm: 6, perKm: 10, bigPieces: 12, bigShare: 0.5);

    test('cerca no cambia nada', () {
      for (final p in [1, 4, 6, 12]) {
        expect(lejos.feeFor(km: 5, pieces: p), base.feeFor(km: 5, pieces: p));
      }
      expect(lejos.feeFor(km: 6, pieces: 6), 0);
    });

    test('lejos se cobra aunque sean 6 piezas, y se suma a lo normal', () {
      // 15 km: 9 km de más × $10 = $90.
      expect(lejos.feeFor(km: 15, pieces: 6), 90);
      // 4 piezas: 15 × $4 × 25% = $15 + $90.
      expect(lejos.feeFor(km: 15, pieces: 4), 105);
      // 1 pieza: $60 + $90.
      expect(lejos.feeFor(km: 15, pieces: 1), 150);
      final q = lejos.quoteFor(km: 15, pieces: 6);
      expect(q.extraKm, 9);
      expect(q.far, 90);
      expect(q.normal, 0);
      expect(q.bigOrder, isFalse);
    });

    test('pedido grande: el cobro por distancia baja a la mitad', () {
      final q = lejos.quoteFor(km: 15, pieces: 12);
      expect(q.bigOrder, isTrue);
      expect(q.fee, 45);
      final gratisGrande = base.withFarCharge(fromKm: 6, perKm: 10, bigPieces: 12, bigShare: 0);
      expect(gratisGrande.feeFor(km: 15, pieces: 12), 0);
    });

    test('tabla de 10, 15, 20 y 25 km (lo que se le propuso a Alfonso)', () {
      List<int> fila(double km) => [1, 4, 6, 12].map((p) => lejos.feeFor(km: km, pieces: p)).toList();
      expect(fila(10), [80, 50, 40, 20]);
      expect(fila(15), [150, 105, 90, 45]);
      expect(fila(20), [220, 160, 140, 70]);
      expect(fila(25), [290, 215, 190, 95]);
    });

    test('vacío o \$0 = sin cobro extra; se guarda y se lee', () {
      expect(base.withFarCharge(fromKm: 6, perKm: 0).hasFarCharge, isFalse);
      expect(base.withFarCharge(fromKm: null, perKm: 10).hasFarCharge, isFalse);
      final back = ShippingRules.fromMap(lejos.toMap());
      expect(back.hasFarCharge, isTrue);
      expect(back.farFromKm, 6);
      expect(back.farPerKm, 10);
      expect(back.farBigPieces, 12);
      expect(back.farBigShare, 0.5);
      expect(back.feeFor(km: 15, pieces: 6), 90);
      // Las otras copias no lo pierden.
      expect(lejos.copyWith(pricePerKm: 5).hasFarCharge, isTrue);
      expect(lejos.withSimpleTiers(smallShare: 0.5, freeFrom: 6).farPerKm, 10);
      expect(lejos.withLimits(maxKm: 20).farFromKm, 6);
      expect(lejos.withCountedProducts(['a']).farBigPieces, 12);
      expect(lejos.withFarCharge().withLimits(maxKm: 20).maxKm, 20);
    });

    test('apagado: nada', () {
      expect(lejos.copyWith(enabled: false).feeFor(km: 15, pieces: 6), 0);
    });
  });

  group('lo que ve el cliente', () {
    final lejos = base.withFarCharge(fromKm: 6, perKm: 10, bigPieces: 12, bigShare: 0.5);

    testWidgets('por qué paga envío: lejos y donas que no cuentan', (tester) async {
      final items = [_choco(2), _donas(4)];
      final q = lejos.quoteFor(km: 15, pieces: lejos.countedPieces(items));
      await tester.pumpWidget(_app(ShippingWhy(
        quote: q,
        rules: lejos,
        notCounted: lejos.notCountedNames(items),
        notCountedPieces: 4,
        ofWhat: ' de chocolatín o croissant',
        missingForFree: 4,
      )));
      expect(
          find.text(r'Vives a ≈ 15 km. Desde 6 km se cobran $10 por cada km de más, por la gasolina '
              r'de ida y vuelta y el tiempo: 9 km × $10 = $90.'),
          findsOneWidget);
      // Una pista a la vez: primero quitar lo normal.
      expect(find.textContaining('baja a la mitad'), findsNothing);
      expect(find.text('Donas no cuentan para el envío, solo chocolatín y croissants (llevas 2).'),
          findsOneWidget);
      expect(find.text('Con 4 piezas más de chocolatín o croissant, solo pagas lo de la distancia.'),
          findsOneWidget);
    });

    testWidgets('cerca, con donas: cuánto falta para el envío gratis', (tester) async {
      final items = [_choco(2), _donas(4)];
      final q = base.quoteFor(km: 5, pieces: base.countedPieces(items));
      await tester.pumpWidget(_app(ShippingWhy(
        quote: q,
        rules: base,
        notCounted: base.notCountedNames(items),
        notCountedPieces: 4,
        ofWhat: ' de chocolatín o croissant',
        missingForFree: 4,
      )));
      expect(find.textContaining('Vives a'), findsNothing);
      expect(find.textContaining('Donas no cuentan para el envío'), findsOneWidget);
      expect(find.text('Con 4 piezas más de chocolatín o croissant, el envío es gratis.'), findsOneWidget);
    });

    testWidgets('lejos con 6 chocolatines y 2 donas: las donas no se explican (no cambian nada)',
        (tester) async {
      final items = [_choco(6), _donas(2)];
      final q = lejos.quoteFor(km: 15, pieces: lejos.countedPieces(items));
      await tester.pumpWidget(_app(ShippingWhy(
        quote: q,
        rules: lejos,
        notCounted: lejos.notCountedNames(items),
        notCountedPieces: 2,
      )));
      expect(find.textContaining('Donas no cuentan'), findsNothing);
      expect(find.text('Con 6 piezas más, el cobro por distancia baja a la mitad.'), findsOneWidget);
    });

    testWidgets('pedido grande lejos', (tester) async {
      final q = lejos.quoteFor(km: 15, pieces: 12);
      await tester.pumpWidget(_app(ShippingWhy(quote: q, rules: lejos)));
      expect(find.text('Por ser pedido grande, el cobro por distancia baja a la mitad.'), findsOneWidget);
    });

    test('barra del carrito: le avisa que vive lejos', () {
      expect(cartBarNote(null, farFee: 90, km: 15), r'Vives a ≈ 15 km: envío $90');
      expect(cartBarNote(null), isNull);
      expect(farBigLabel(0), 'ya no se cobra');
      expect(farBigLabel(0.25), 'baja al 25%');
    });

    testWidgets('aviso de mínimo con donas', (tester) async {
      final r = base.withLimits(minPiecesFromKm: 10, minPieces: 6);
      final l = r.limitForItems(km: 12, items: [_choco(2), _donas(6)])!;
      await tester.pumpWidget(_app(DeliveryLimitNotice(limit: l)));
      expect(find.textContaining('Donas no cuentan para el mínimo (llevas 2 que sí).'), findsOneWidget);
    });

    testWidgets('Ajustes: tabla con el cobro por lejos y el mínimo', (tester) async {
      final r = lejos.withLimits(minPiecesFromKm: 10, minPieces: 6, maxKm: 20);
      expect(ShippingExamples.columnsFor(r), [1, 4, 6, 12]);
      expect(ShippingExamples.cell(r, 15, 4), 'mín. 6');
      expect(ShippingExamples.cell(r, 15, 6), r'$90');
      expect(ShippingExamples.cell(r, 25, 12), 'no llega');
      await tester.pumpWidget(_app(SizedBox(width: 380, child: ShippingExamples(rules: r))));
      expect(find.text('12 piezas'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
