import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/logic/market.dart';
import 'package:panaderoso_pedidos/models.dart';

const _choco = Product(id: 'choco', name: 'Chocolatín', price: 35);
const _jamon = Product(id: 'jamon', name: 'Croissant jamón y queso', price: 45);
const _pizza = Product(id: 'pizza', name: 'Croissant de pizza', price: 45);
const _donas = Product(id: 'donas', name: 'Donas', price: 25);

void main() {
  group('Precios fijos del mercadito', () {
    test('se leen de config/mercadito ("precios") y lo que no sirve se ignora', () {
      expect(marketPricesFrom(null), isEmpty);
      expect(marketPricesFrom({'extras': []}), isEmpty, reason: 'sin precios fijos todavía');
      expect(marketPricesFrom({'precios': 'basura'}), isEmpty);
      expect(
        marketPricesFrom({
          'precios': {'choco': 30, 'jamon': 35.0, 'pizza': 40, '': 10, 'malo': 'x', 'neg': -5},
        }),
        {'choco': 30.0, 'jamon': 35.0, 'pizza': 40.0},
      );
    });

    test('al abrir un mercadito: el precio fijo si lo pusiste; si no, el de domicilio', () {
      final fixed = marketPricesFrom({
        'precios': {'choco': 30, 'jamon': 35, 'pizza': 40},
      });
      expect([
        for (final p in [_choco, _jamon, _pizza, _donas]) marketStartPrice(p, fixed)
      ], [
        30,
        35,
        40,
        25
      ]);
      // Los de domicilio no cambian.
      expect(_choco.price, 35);
    });

    test('"Igual que la vez pasada" copia las piezas pero el precio fijo gana', () {
      const last = Market(id: 'm1', date: '2026-12-06', items: [
        MarketItem(productId: 'choco', name: 'Chocolatín', price: 35, qty: 24),
        MarketItem(productId: 'donas', name: 'Donas', price: 20, qty: 12),
        MarketItem(productId: 'extra-cafe', name: 'Café', price: 25, qty: 16),
      ]);
      final fixed = {'choco': 30.0};
      const extras = [MarketExtra(id: 'extra-cafe', name: 'Café', price: 28)];
      expect([
        for (final it in last.items) sameAsLastPrice(it, fixed, extras)
      ], [
        30, // precio fijo del mercadito
        20, // sin precio fijo: el de la vez pasada
        28, // el café con su precio guardado
      ]);
      // Sin precios fijos, todo igual que la vez pasada.
      expect([for (final it in last.items) sameAsLastPrice(it, const {}, const [])], [35, 20, 25]);
    });
  });
}
