import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/logic/archive.dart';
import 'package:panaderoso_pedidos/logic/customers.dart';
import 'package:panaderoso_pedidos/logic/day_route.dart';
import 'package:panaderoso_pedidos/logic/eta.dart';
import 'package:panaderoso_pedidos/logic/manual_orders.dart';
import 'package:panaderoso_pedidos/logic/promos.dart';
import 'package:panaderoso_pedidos/models.dart';

const _choco = OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 10);
const _donas = OrderItem(
  productId: 'donas',
  name: 'Donas',
  price: 25,
  qty: 0,
  flavors: {'Chocolate': 5, 'Caramelo': 3, 'Glaseado': 0},
);

Map<String, dynamic> _data({
  bool delivered = true,
  bool paid = true,
  PaymentMethod pay = PaymentMethod.efectivo,
  String date = '2026-12-01',
  int fee = 0,
  PickupPoint? pickup,
  OrderStatus? previous,
}) =>
    manualOrderData(
      name: '  Sra. Lupe ',
      phone: '81 1234 5678',
      address: 'Calle 5 #123',
      items: const [_choco, _donas, OrderItem(productId: 'pizza', name: 'Croissant de pizza', price: 40, qty: 0)],
      deliveryDate: date,
      slot: '15:00',
      payment: pay,
      paid: paid,
      delivered: delivered,
      shippingFee: fee,
      pickup: pickup,
      previous: previous,
    );

BakeryOrder _order(Map<String, dynamic> m, [String id = 'x']) => BakeryOrder.fromMap(id, m);

void main() {
  group('pedido a mano', () {
    test('se guarda sin cuenta, marcado a mano y con los panes limpios', () {
      final m = _data();
      expect(m['manual'], isTrue);
      expect(m['customerId'], '');
      expect(m['customerName'], 'Sra. Lupe');
      // Sin el pan en 0 y las donas con la suma de sus sabores (sin el sabor en 0).
      final items = (m['items'] as List).cast<Map<String, dynamic>>();
      expect(items.map((i) => i['productId']), ['choco', 'donas']);
      expect(items[1]['qty'], 8);
      expect(items[1]['sabores'], {'Chocolate': 5, 'Caramelo': 3});
      expect(m['pieces'], 18);
      expect(m['subtotal'], 10 * 35 + 8 * 25);
      expect(m['total'], 550);
    });

    test('no lleva nada de la tarjeta de lealtad ni regalos', () {
      final m = _data();
      expect(m.containsKey('lealtadPiezas'), isFalse);
      final o = _order(m);
      expect(o.loyaltyPieces, isNull);
      expect(o.giftCount(), 0);
      expect(o.manual, isTrue);
    });

    test('entregado y pagado en efectivo cuenta como cobrado', () {
      final o = _order(_data());
      expect(o.status, OrderStatus.entregado);
      expect(o.cashCollected, isTrue);
      expect(o.paymentVerified, isFalse);
    });

    test('transferencia pagada queda verificada; sin pagar, por cobrar', () {
      final paid = _order(_data(pay: PaymentMethod.transferencia));
      expect(paid.paymentVerified, isTrue);
      expect(paid.cashCollected, isFalse);
      final unpaid = _order(_data(pay: PaymentMethod.transferencia, paid: false));
      expect(unpaid.paymentVerified, isFalse);
    });

    test('sin entregar queda confirmado, o como ya estaba si se cambia', () {
      expect(_order(_data(delivered: false)).status, OrderStatus.confirmado);
      expect(_order(_data(delivered: false, previous: OrderStatus.enCamino)).status, OrderStatus.enCamino);
      expect(_order(_data(delivered: false, previous: OrderStatus.entregado)).status, OrderStatus.confirmado);
      expect(_order(_data(previous: OrderStatus.confirmado)).status, OrderStatus.entregado);
    });

    test('el envío se suma al total (y nunca negativo)', () {
      expect(_data(fee: 30)['total'], 580);
      expect(_data(fee: -5)['shippingFee'], 0);
    });

    test('día especial: se entrega en el punto', () {
      const fime = PickupPoint(name: 'FIME', lat: 25.72, lng: -100.31);
      final o = _order(_data(pickup: fime));
      expect(o.isPickup, isTrue);
      expect(o.address, 'Entrega en FIME');
      expect(o.lat, 25.72);
    });
  });

  group('Historial', () {
    test('lo entregado a mano cuenta en lo vendido y lo cobrado', () {
      final s = SalesSummary.of([
        _order(_data()),
        _order(_data(pay: PaymentMethod.transferencia, paid: false)),
      ]);
      expect(s.delivered, 2);
      expect(s.pieces, 36);
      expect(s.sold, 1100);
      expect(s.cash, 550);
      expect(s.unpaid, 550);
      expect(s.unpaidCount, 1);
    });

    test('un día sin reparto en la app se archiva en cuanto todo está entregado', () {
      final o = _order(_data(date: '2026-12-01'));
      expect(finishedDates([o], today: '2026-12-01', days: const {}), {'2026-12-01'});
      final pending = _order(_data(date: '2026-12-01', delivered: false));
      expect(finishedDates([pending], today: '2026-12-01', days: const {}), isEmpty);
    });

    test('uno de un día que ya pasó va directo al Historial', () {
      final o = _order(_data(date: '2026-11-28', delivered: false));
      expect(finishedDates([o], today: '2026-12-01', days: const {}), {'2026-11-28'});
    });
  });

  group('sin cuenta', () {
    test('no sale en las tarjetas de lealtad ni en Clientes', () {
      final o = _order(_data());
      expect(customersLoyalty([o], const PromoRules()), isEmpty);
      expect(summarizeCustomers(const [], [o]), isEmpty);
    });

    test('en la ruta cuenta como parada pero no lleva renglón propio', () {
      final manual = _order(_data(delivered: false), 'm');
      final app = BakeryOrder.fromMap('a', {
        ..._data(delivered: false),
        'manual': false,
        'customerId': 'uid-ana',
      });
      expect(aheadByCustomer([manual, app]), {'uid-ana': 1});
      final eta = etaMinutes([('', null), ('uid-ana', null)], (25.7, -100.3), stopMinutes: 4, unknownLegMinutes: 6);
      expect(eta.keys, ['uid-ana']);
      expect(eta['uid-ana'], 16); // 6 + 4 de la parada de antes + 6
    });
  });

  group('horario que se propone', () {
    final now = DateTime(2026, 12, 1, 15, 20);
    const day = DeliveryDay(date: '2026-12-01', open: true, slots: ['16:00', '12:00', '14:00']);

    test('hoy con reparto: el último horario que ya empezó', () {
      expect(manualDefaultSlot(day, date: '2026-12-01', now: now), '14:00');
      expect(manualDefaultSlot(day, date: '2026-12-01', now: DateTime(2026, 12, 1, 9)), '12:00');
    });

    test('otro día con reparto: el primero', () {
      const d = DeliveryDay(date: '2026-11-28', open: true, slots: ['10:00', '09:00']);
      expect(manualDefaultSlot(d, date: '2026-11-28', now: now), '09:00');
    });

    test('sin reparto: la hora de ahora (hoy) o mediodía', () {
      expect(manualDefaultSlot(null, date: '2026-12-01', now: now), '15:00');
      expect(manualDefaultSlot(null, date: '2026-11-29', now: now), '12:00');
    });
  });

  test('quien ya pidió a mano: el más reciente primero, sin repetir', () {
    final a = _order({..._data(date: '2026-11-20'), 'customerName': 'Sra. Lupe', 'phone': '111'});
    final b = _order({..._data(date: '2026-11-28'), 'customerName': 'sra. lupe ', 'phone': '222'});
    final c = _order({..._data(date: '2026-11-25'), 'customerName': 'Don Beto'});
    const fime = PickupPoint(name: 'FIME', lat: 1, lng: 2);
    final d = _order({..._data(date: '2026-11-30', pickup: fime), 'customerName': 'Profe Ana'});
    final notManual = _order({..._data(), 'manual': false, 'customerId': 'u', 'customerName': 'Con app'});
    final list = manualCustomers([a, b, c, d, notManual]);
    expect(list.map((x) => x.name), ['Profe Ana', 'sra. lupe', 'Don Beto']);
    expect(list[1].phone, '222');
    expect(list.first.address, ''); // los de días especiales no traen dirección
  });

  group('cupo', () {
    const products = [
      Product(id: 'choco', name: 'Chocolatín', price: 35, stockGroup: 'Masa de croissant'),
      Product(id: 'pizza', name: 'Croissant de pizza', price: 40, stockGroup: 'Masa de croissant'),
      Product(id: 'donas', name: 'Donas', price: 25),
    ];
    const day = DeliveryDay(
      date: '2026-12-01',
      open: true,
      slots: ['15:00'],
      stock: {'g:masa de croissant': 20, 'p:donas': 12},
    );

    test('avisa cuánto se pasa de cada grupo', () {
      const stock = DayStock(date: '2026-12-01', used: {'g:masa de croissant': 15, 'p:donas': 2});
      final over = manualOverQuota(day: day, stock: stock, items: const [_choco, _donas], products: products);
      expect(over, [('Masa de croissant', 5)]);
    });

    test('al cambiar un pedido no cuenta dos veces sus propios panes', () {
      const stock = DayStock(date: '2026-12-01', used: {'g:masa de croissant': 20});
      final over = manualOverQuota(
        day: day,
        stock: stock,
        items: const [_choco],
        previous: const [_choco],
        products: products,
      );
      expect(over, isEmpty);
    });

    test('un día sin cupo no avisa nada', () {
      const free = DeliveryDay(date: '2026-12-01', open: true, slots: ['15:00']);
      expect(manualOverQuota(day: free, items: const [_choco], products: products), isEmpty);
    });
  });
}
