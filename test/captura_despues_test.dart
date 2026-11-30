import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/customer/my_orders_page.dart';

BakeryOrder _o(
  String date, {
  PaymentMethod pay = PaymentMethod.transferencia,
  String? proof,
  bool verified = false,
  OrderStatus status = OrderStatus.recibido,
}) =>
    BakeryOrder(
      id: 'o1',
      customerId: 'c',
      customerName: 'Toño',
      phone: '',
      address: '',
      items: [OrderItem(productId: 'p', name: 'Chocolatín', price: 35, qty: 2)],
      deliveryDate: date,
      slot: '16:00',
      paymentMethod: pay,
      paymentProofPath: proof,
      paymentVerified: verified,
      status: status,
    );

final _now = DateTime(2026, 11, 30, 14, 30);

void main() {
  group('Subir la captura después (Mis pedidos)', () {
    test('transferencia sin captura: sí se ofrece subirla', () {
      expect(proofMissing(_o('2026-12-02'), _now), isTrue);
      // Con dos repartos el mismo día el id trae "-2".
      expect(proofMissing(_o('2026-12-02-2'), _now), isTrue);
    });

    test('efectivo, con captura, ya verificado o cancelado: no', () {
      expect(proofMissing(_o('2026-12-02', pay: PaymentMethod.efectivo), _now), isFalse);
      expect(proofMissing(_o('2026-12-02', proof: 'payment-proofs/c/1.jpg'), _now), isFalse);
      expect(proofMissing(_o('2026-12-02', verified: true), _now), isFalse);
      expect(proofMissing(_o('2026-12-02', status: OrderStatus.cancelado), _now), isFalse);
    });

    test('si paga al recibir: se puede subir hasta 3 días después de la entrega', () {
      expect(proofMissing(_o('2026-11-30', status: OrderStatus.entregado), _now), isTrue);
      expect(proofMissing(_o('2026-11-27', status: OrderStatus.entregado), _now), isTrue);
      expect(proofMissing(_o('2026-11-26', status: OrderStatus.entregado), _now), isFalse);
    });
  });
}
