import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/logic/archive.dart';
import 'package:panaderoso_pedidos/logic/demand.dart';
import 'package:panaderoso_pedidos/logic/manual_orders.dart';
import 'package:panaderoso_pedidos/logic/move_order.dart';
import 'package:panaderoso_pedidos/models.dart';

const _choco = OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 3);

BakeryOrder _order({
  String id = 'p1',
  String customer = 'uid1',
  String date = '2026-12-12',
  String slot = '09:00',
  int minutes = 60,
  OrderStatus status = OrderStatus.entregado,
  bool manual = false,
  String? pickup,
  String? movedFrom,
  String? movedFromSlot,
}) =>
    BakeryOrder(
      id: id,
      customerId: customer,
      customerName: 'Clara',
      phone: '',
      address: 'Calle 1',
      items: const [_choco],
      deliveryDate: date,
      slot: slot,
      slotMinutes: minutes,
      paymentMethod: PaymentMethod.transferencia,
      paymentVerified: true,
      status: status,
      manual: manual,
      pickupName: pickup,
      movedFromDate: movedFrom,
      movedFromSlot: movedFromSlot,
    );

/// El pedido como queda en Firestore después de moverlo.
BakeryOrder _apply(BakeryOrder o, Map<String, dynamic> changes) {
  final moved = changes['movedFrom'] as Map?;
  return BakeryOrder.fromMap(o.id, {
    'customerId': o.customerId,
    'customerName': o.customerName,
    'items': [for (final i in o.items) i.toMap()],
    'paymentMethod': o.paymentMethod.name,
    'paymentVerified': o.paymentVerified,
    'status': o.status.name,
    'manual': o.manual,
    'deliveryDate': changes['deliveryDate'],
    'slot': changes['slot'],
    'slotMinutes': changes['slotMinutes'],
    'movedFrom': moved,
  });
}

const _sat = DeliveryDay(date: '2026-12-12', open: true, slots: ['09:00', '10:00', '11:00']);
const _tue = DeliveryDay(date: '2026-12-08', open: true, slots: ['16:00', '17:00'], closed: true);

void main() {
  group('a quién se le avisa', () {
    test('solo a pedidos pendientes de clientes con la app', () {
      expect(moveCanNotify(_order(status: OrderStatus.confirmado)), isTrue);
      expect(moveCanNotify(_order(status: OrderStatus.recibido)), isTrue);
      // Ya entregado: solo se corrige la fecha, no se le molesta.
      expect(moveCanNotify(_order()), isFalse);
      expect(moveCanNotify(_order(status: OrderStatus.cancelado)), isFalse);
      // Anotado a mano: no tiene cuenta.
      expect(moveCanNotify(_order(status: OrderStatus.confirmado, manual: true, customer: '')), isFalse);
    });
  });

  group('horario que se propone', () {
    test('el mismo si el reparto lo tiene; si no, el más cercano', () {
      expect(moveDefaultSlot(_order(slot: '10:00'), _sat), '10:00');
      expect(moveDefaultSlot(_order(slot: '09:00'), _tue), '16:00');
      expect(moveDefaultSlot(_order(slot: '18:30'), _tue), '17:00');
    });

    test('sin reparto ese día, se queda la misma hora', () {
      expect(moveDefaultSlot(_order(slot: '10:00'), null), '10:00');
      expect(moveDefaultSlot(_order(slot: ''), null), '12:00');
    });
  });

  group('qué se guarda', () {
    test('entregado a un día que ya pasó: nueva fecha y de dónde venía, sin tocar lo demás', () {
      final o = _order();
      final c = moveOrderChanges(o, to: '2026-12-08', slot: '16:00', slotMinutes: 60);
      expect(c['deliveryDate'], '2026-12-08');
      expect(c['slot'], '16:00');
      expect(c['slotMinutes'], 60);
      expect(c['movedFrom'], {'date': '2026-12-12', 'slot': '09:00', 'slotMinutes': 60});
      // Nada de estado, pagos, panes, lealtad ni saldo.
      expect(c.keys.toSet(), {'deliveryDate', 'slot', 'slotMinutes', 'movedFrom'});
    });

    test('pendiente: el aviso de "ya voy cerca" vuelve a servir el día nuevo', () {
      final c = moveOrderChanges(_order(status: OrderStatus.confirmado),
          to: '2026-12-14', slot: '09:00', slotMinutes: 30);
      expect(c['nearNotified'], isFalse);
      expect(c['llegadaAvisada'], isFalse);
      expect(c.containsKey('status'), isFalse);
    });

    test('regresarlo a como estaba quita el letrero de "movido"', () {
      final o = _order(date: '2026-12-08', slot: '16:00', movedFrom: '2026-12-12', movedFromSlot: '09:00');
      final c = moveOrderChanges(o, to: '2026-12-12', slot: '09:00', slotMinutes: 60);
      expect(c.containsKey('movedFrom'), isTrue);
      expect(c['movedFrom'], isNull);
      expect(_apply(o, c).wasMoved, isFalse);
    });

    test('si no cambia nada, no hay nada que guardar', () {
      final o = _order();
      expect(moveIsSame(o, to: '2026-12-12', slot: '09:00', slotMinutes: 60), isTrue);
      expect(moveIsSame(o, to: '2026-12-12', slot: '10:00', slotMinutes: 60), isFalse);
      expect(moveIsSame(o, to: '2026-12-08', slot: '09:00', slotMinutes: 60), isFalse);
      expect(moveIsSame(o, to: '2026-12-12', slot: '09:00', slotMinutes: 30), isFalse);
    });
  });

  group('lugar de entrega', () {
    test('ya entregado: no importa', () {
      expect(movePlaceNote(_order(), const DeliveryDay(
        date: '2026-12-14', open: true, slots: ['07:45'],
        pickup: PickupPoint(name: 'FIME', lat: 25.7, lng: -100.3),
      )), isNull);
    });

    test('pendiente: avisa si el día es de otro tipo, el pedido se queda igual', () {
      const fime = DeliveryDay(
        date: '2026-12-14', open: true, slots: ['07:45'],
        pickup: PickupPoint(name: 'FIME', lat: 25.7, lng: -100.3),
      );
      final casa = _order(status: OrderStatus.confirmado);
      final enFime = _order(status: OrderStatus.confirmado, pickup: 'FIME');
      expect(movePlaceNote(casa, _sat), isNull);
      expect(movePlaceNote(enFime, fime), isNull);
      expect(movePlaceNote(casa, fime), contains('a domicilio'));
      expect(movePlaceNote(enFime, _sat), contains('recoger en FIME'));
      expect(movePlaceNote(enFime, null), contains('recoger en FIME'));
    });
  });

  group('lo que pasó con el pedido del cliente despistado', () {
    // Pidió para el sábado 12 un pan que ya se le entregó el martes 8.
    final despistado = _order();
    final otro = _order(id: 'p2', customer: 'uid2', status: OrderStatus.confirmado, slot: '10:00');
    final movido = _apply(despistado, moveOrderChanges(despistado, to: '2026-12-08', slot: '16:00', slotMinutes: 60));
    const today = '2026-12-11';
    final days = {for (final d in [_sat, _tue]) d.date: d};

    test('ya no cuenta en la Demanda del sábado', () {
      expect(demandForDay('2026-12-12', [despistado, otro]).pieces, 6);
      expect(demandForDay('2026-12-12', [movido, otro]).pieces, 3);
    });

    test('se va al Historial del martes y cuenta en sus ventas', () {
      final done = finishedDates([movido, otro], today: today, days: days);
      expect(done, contains('2026-12-08'));
      expect(done, isNot(contains('2026-12-12')));
      final martes = [movido].where((o) => done.contains(o.deliveryDate)).toList();
      final s = SalesSummary.of(martes);
      expect(s.delivered, 1);
      expect(s.sold, 105);
    });

    test('el cupo del sábado se libera (se aparta de nuevo solo si regresa)', () {
      const products = [Product(id: 'choco', name: 'Chocolatín', price: 35)];
      const conCupo = DeliveryDay(date: '2026-12-12', open: true, slots: ['09:00'], stock: {'p:choco': 4});
      // Antes: 6 apartados de 4 → pasarle otro pedido de 3 al sábado se pasa por 5.
      const lleno = DayStock(date: '2026-12-12', used: {'p:choco': 6});
      final over = manualOverQuota(day: conCupo, stock: lleno, items: const [_choco], products: products);
      expect(over, [('Chocolatín', 5)]);
      // Ya movido (el servidor recuenta: quedan 3) → cabe uno de 1 sin pasarse.
      const libre = DayStock(date: '2026-12-12', used: {'p:choco': 3});
      expect(
        manualOverQuota(
          day: conCupo,
          stock: libre,
          items: const [OrderItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 1)],
          products: products,
        ),
        isEmpty,
      );
    });
  });
}
