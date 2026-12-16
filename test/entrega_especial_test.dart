import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/pickup_points.dart';
import 'package:panaderoso_pedidos/logic/shipping.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/delivery_limit_notice.dart';
import 'package:panaderoso_pedidos/ui/pickup_widgets.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

Widget _app(Widget child) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

BakeryOrder _order(String date, {String? pickup}) => BakeryOrder(
      id: 'o',
      customerId: 'c',
      customerName: 'Ana',
      phone: '',
      address: pickup == null ? 'Calle 1' : 'Entrega en $pickup',
      items: const [OrderItem(productId: 'p', name: 'Chocolatín', price: 30, qty: 3)],
      deliveryDate: date,
      slot: '10:00',
      paymentMethod: PaymentMethod.efectivo,
      pickupName: pickup,
    );

const _acuity = PickupPoint(name: 'Acuity', lat: 25.7, lng: -100.3, notes: 'Recepción', forCustomers: true);
const _fime = PickupPoint(name: 'FIME', lat: 25.72, lng: -100.31);

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('lugares guardados', () {
    test('el switch se guarda en config/puntos pero no en el día', () {
      final p = PickupPoint.fromMap({'name': 'Acuity', 'lat': 25.7, 'lng': -100.3, 'notes': 'Recepción', 'clientes': true})!;
      expect(p.forCustomers, isTrue);
      expect(p.toSavedMap()['clientes'], isTrue);
      expect(p.toMap().containsKey('clientes'), isFalse);
      expect(_fime.toSavedMap().containsKey('clientes'), isFalse);
      expect(PickupPoint.fromMap(_fime.toSavedMap())!.forCustomers, isFalse);
    });

    test('solo se ofrecen los que prendió el dueño', () {
      expect(customerPickupPoints([_acuity, _fime]).map((p) => p.name), ['Acuity']);
      expect(chosenPickupPoint([_acuity, _fime], 'acuity')?.name, 'Acuity');
      // FIME no está prendido; vacío o null = a domicilio.
      expect(chosenPickupPoint([_acuity, _fime], 'FIME'), isNull);
      expect(chosenPickupPoint([_acuity], ''), isNull);
      expect(chosenPickupPoint([_acuity], null), isNull);
      // Lo apagó mientras el cliente pedía: vuelve a su dirección.
      expect(chosenPickupPoint([_acuity.copyWith(forCustomers: false)], 'Acuity'), isNull);
    });

    test('abrir un día especial en Acuity no le apaga el switch', () {
      final reopened = upsertPickupPoint([_fime, _acuity], _acuity.copyWith(forCustomers: false, notes: 'Lobby'),
          keepCustomerSwitch: true);
      expect(reopened.map((p) => p.name), ['FIME', 'Acuity']);
      expect(reopened.last.forCustomers, isTrue);
      expect(reopened.last.notes, 'Lobby');
      // Un lugar nuevo va al final.
      const nuevo = PickupPoint(name: 'Tec', lat: 1, lng: 2);
      expect(upsertPickupPoint([_acuity], nuevo, keepCustomerSwitch: true).map((p) => p.name), ['Acuity', 'Tec']);
    });

    test('desde Ajustes: cambiarle el nombre lo deja en su lugar y se puede apagar', () {
      final renamed = upsertPickupPoint([_acuity, _fime], _acuity.copyWith(name: 'Acuity Monterrey'),
          replacing: _acuity);
      expect(renamed.map((p) => p.name), ['Acuity Monterrey', 'FIME']);
      final off = upsertPickupPoint([_acuity, _fime], _acuity.copyWith(forCustomers: false), replacing: _acuity);
      expect(off.first.forCustomers, isFalse);
      expect(off.length, 2);
    });
  });

  group('etiquetas del dueño', () {
    test('un día a domicilio con algunos en Acuity sigue siendo a domicilio', () {
      final orders = [
        _order('2026-12-18', pickup: 'FIME'),
        _order('2026-12-18', pickup: 'FIME'),
        _order('2026-12-19'),
        _order('2026-12-19', pickup: 'Acuity'),
        _order('2026-12-20', pickup: 'Acuity'),
      ];
      expect(pickupNameByDate(orders), {'2026-12-18': 'FIME', '2026-12-20': 'Acuity'});
      expect(sharedPickupName([_order('x', pickup: 'Acuity'), _order('x', pickup: 'FIME')]), isNull);
      expect(sharedPickupName(const []), isNull);
    });
  });

  group('lo que ve el cliente', () {
    testWidgets('entrega especial elegida: sin envío y dónde lo encuentran', (tester) async {
      await tester.pumpWidget(_app(const ChosenPickupNotice(point: _acuity)));
      expect(find.text('Entrega especial en Acuity'), findsOneWidget);
      expect(find.textContaining('sin costo de envío'), findsOneWidget);
      expect(find.text('Recepción'), findsOneWidget);
    });

    testWidgets('fuera de la zona: le sugiere la entrega especial con un botón', (tester) async {
      PickupPoint? picked;
      const reglas = ShippingRules(enabled: true, pricePerKm: 4, maxKm: 20);
      await tester.pumpWidget(_app(DeliveryLimitNotice(
        limit: reglas.limitFor(km: 24.3, pieces: 12)!,
        points: const [_acuity],
        onPickPoint: (p) => picked = p,
        onWhatsApp: () {},
      )));
      expect(find.textContaining('entrega especial en Acuity'), findsOneWidget);
      // Ya tiene a dónde pedir: no hace falta el "Escríbenos y vemos".
      expect(find.textContaining('vemos cómo le hacemos'), findsNothing);
      await tester.tap(find.text('Entrega en Acuity'));
      expect(picked?.name, 'Acuity');
    });
  });
}
