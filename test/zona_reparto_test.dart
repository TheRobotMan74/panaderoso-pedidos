import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/shipping.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/delivery_limit_notice.dart';
import 'package:panaderoso_pedidos/ui/owner/settings_page.dart' show DeliveryZoneSummary;
import 'package:panaderoso_pedidos/ui/theme.dart';

Widget _app(Widget child) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  // Punto de salida en Guadalupe; una casa en San Nicolás (≈ 17.5 km de camino)
  // y otra a ≈ 10.1 km.
  const baseLat = 25.66, baseLng = -100.2;
  const lejos = (25.75, -100.29);
  const cerca = (25.6886, -100.1296);
  DeliveryLimit? limite(ShippingRules r, (double, double) casa, int piezas) => r.limitForTrip(
        baseLat: baseLat,
        baseLng: baseLng,
        homeLat: casa.$1,
        homeLng: casa.$2,
        items: [OrderItem(productId: 'cr', name: 'Croissant de pizza', price: 50, qty: piezas)],
      );
  final reglas = const ShippingRules(enabled: true, pricePerKm: 4)
      .withLimits(maxKm: 20, minPiecesFromKm: 10, minPieces: 6);

  group('zona de reparto', () {
    test('sin reglas no se detiene ningún pedido (lo de antes)', () {
      const r = ShippingRules(enabled: true);
      expect(r.hasLimits, isFalse);
      expect(limite(r, lejos, 1), isNull);
      expect(r.limitFor(km: 500, pieces: 1), isNull);
    });

    test('lejos y pocas piezas: le faltan', () {
      final l = limite(reglas, lejos, 3);
      expect(l, isA<TooFew>());
      expect((l as TooFew).missing, 3);
      expect(l.km, closeTo(17.5, 0.05));
    });

    test('lejos con el mínimo: sí se puede', () {
      expect(limite(reglas, lejos, 6), isNull);
      expect(limite(reglas, lejos, 20), isNull);
    });

    test('más allá del máximo: no se lleva, aunque sean muchas piezas', () {
      final r = reglas.withLimits(maxKm: 15, minPiecesFromKm: 10, minPieces: 6);
      expect(limite(r, lejos, 12), isA<TooFar>());
      expect(limite(r, cerca, 6), isNull);
    });

    test('las orillas: justo en el km sí cuenta', () {
      expect(reglas.limitFor(km: 9.99, pieces: 1), isNull);
      expect(reglas.limitFor(km: 10, pieces: 1), isA<TooFew>());
      expect(reglas.limitFor(km: 20, pieces: 6), isNull);
      expect(reglas.limitFor(km: 20.01, pieces: 6), isA<TooFar>());
    });

    test('desde 0 km: el mínimo es para todos', () {
      final r = const ShippingRules().withLimits(minPiecesFromKm: 0, minPieces: 2);
      expect(r.limitFor(km: 0.5, pieces: 1), isA<TooFew>());
      expect(r.limitFor(km: 0.5, pieces: 2), isNull);
    });

    test('aplica aunque el cobro de envío esté apagado', () {
      final r = reglas.copyWith(enabled: false);
      expect(limite(r, lejos, 3), isA<TooFew>());
    });

    test('sin punto de salida o sin la casa en el mapa: no se puede medir y pasa', () {
      final uno = [const OrderItem(productId: 'cr', name: 'Croissant de pizza', price: 50, qty: 1)];
      expect(reglas.limitForTrip(baseLat: null, baseLng: null, homeLat: 25.75, homeLng: -100.29, items: uno),
          isNull);
      expect(reglas.limitForTrip(baseLat: baseLat, baseLng: baseLng, homeLat: null, homeLng: null, items: uno),
          isNull);
    });

    test('mínimo de 0 o 1 pieza, o sin km: es como no tener mínimo', () {
      expect(const ShippingRules().withLimits(minPiecesFromKm: 5, minPieces: 1).hasLimits, isFalse);
      expect(const ShippingRules().withLimits(minPieces: 6).hasLimits, isFalse);
      expect(const ShippingRules().withLimits(maxKm: 0).maxKm, isNull);
    });

    test('se guarda y se lee, y los otros cambios de Ajustes no la borran', () {
      final back = ShippingRules.fromMap(reglas.toMap());
      expect(back.maxKm, 20);
      expect(back.minPiecesFromKm, 10);
      expect(back.minPieces, 6);
      final editado = back.withSimpleTiers(smallShare: 0.5, freeFrom: 8).copyWith(pricePerKm: 5);
      expect(editado.maxKm, 20);
      expect(editado.minPieces, 6);
      // Lo que ya estaba guardado (sin estos campos) sigue sin límites.
      expect(ShippingRules.fromMap({'enabled': true, 'pricePerKm': 4}).hasLimits, isFalse);
      expect(
          ShippingRules.fromMap({'maxKm': null, 'minPiecesFromKm': null, 'minPieces': 0}).hasLimits, isFalse);
    });

    // Los mismos casos corridos en limiteEnvio de functions/index.js (el servidor
    // manda estos textos tal cual si alguien pide con una versión vieja de la app).
    test('mismos mensajes que limiteEnvio de functions/index.js', () {
      expect(limite(reglas, lejos, 3)!.message,
          'Tu dirección queda a ≈ 17.5 km. Desde 10 km, el pedido mínimo es de 6 piezas. Te faltan 3.');
      expect(limite(reglas, lejos, 5)!.message,
          'Tu dirección queda a ≈ 17.5 km. Desde 10 km, el pedido mínimo es de 6 piezas. Te falta 1.');
      expect(limite(reglas, cerca, 1)!.message,
          'Tu dirección queda a ≈ 10.1 km. Desde 10 km, el pedido mínimo es de 6 piezas. Te faltan 5.');
      expect(
          limite(reglas.withLimits(maxKm: 15, minPiecesFromKm: 10, minPieces: 6), lejos, 12)!.message,
          'Tu dirección queda a ≈ 17.5 km y por ahora llevamos a domicilio hasta 15 km. '
          'Escríbenos por WhatsApp y vemos cómo le hacemos.');
      expect(limite(const ShippingRules().withLimits(minPiecesFromKm: 0, minPieces: 2), cerca, 1)!.message,
          'El pedido mínimo a domicilio es de 2 piezas. Te falta 1.');
    });

    test('km con un decimal solo si hace falta', () {
      expect(kmLabel(20), '20 km');
      expect(kmLabel(17.512), '17.5 km');
      expect(kmLabel(9.96), '10 km');
    });
  });

  group('lo que ve el cliente', () {
    test('barra del carrito', () {
      expect(cartBarNote(null), isNull);
      expect(cartBarNote(reglas.limitFor(km: 12, pieces: 2)), 'A tu casa: mínimo 6 piezas');
      expect(cartBarNote(reglas.limitFor(km: 30, pieces: 2)), 'Tu casa queda fuera de la zona de reparto');
    });

    testWidgets('le faltan piezas: cuántas y botón para agregar pan', (tester) async {
      var added = 0;
      await tester.pumpWidget(_app(DeliveryLimitNotice(
        limit: reglas.limitFor(km: 17.5, pieces: 3)!,
        onAddMore: () => added++,
        onWhatsApp: () {},
      )));
      expect(find.text('Te faltan 3 piezas para llevarlo a tu casa'), findsOneWidget);
      expect(find.textContaining('Desde 10 km el pedido mínimo es de 6 piezas'), findsOneWidget);
      expect(find.text('Escríbenos'), findsNothing);
      await tester.tap(find.text('Agregar más pan'));
      expect(added, 1);
    });

    testWidgets('muy lejos: WhatsApp, otra dirección y punto fijo', (tester) async {
      var wa = 0;
      await tester.pumpWidget(_app(DeliveryLimitNotice(
        limit: reglas.limitFor(km: 24.3, pieces: 12)!,
        pickupDays: true,
        onAddMore: () {},
        onChangeAddress: () {},
        onWhatsApp: () => wa++,
      )));
      expect(find.text('Tu dirección queda fuera de nuestra zona de reparto'), findsOneWidget);
      expect(find.textContaining('24.3 km'), findsOneWidget);
      expect(find.textContaining('punto fijo'), findsOneWidget);
      expect(find.text('Otra dirección'), findsOneWidget);
      expect(find.text('Agregar más pan'), findsNothing);
      await tester.tap(find.text('Escríbenos'));
      expect(wa, 1);
    });
  });

  group('Ajustes', () {
    testWidgets('resumen con lo que cuesta ir y volver', (tester) async {
      await tester.pumpWidget(_app(DeliveryZoneSummary(rules: reglas)));
      expect(find.text('✅ Hasta 10 km: piden lo que quieran.'), findsOneWidget);
      expect(find.text('🧺 De 10 km a 20 km: mínimo 6 piezas.'), findsOneWidget);
      expect(find.textContaining('🚫 Más de 20 km'), findsOneWidget);
      expect(find.textContaining('Ir y volver a 20 km ≈ \$160'), findsOneWidget);
    });

    testWidgets('sin reglas lo dice claro', (tester) async {
      await tester.pumpWidget(_app(const DeliveryZoneSummary(rules: ShippingRules(enabled: true))));
      expect(find.textContaining('a cualquier distancia y sin pedido mínimo'), findsOneWidget);
    });
  });
}
