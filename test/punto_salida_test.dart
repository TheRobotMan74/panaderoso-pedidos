import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/logic/geo.dart';
import 'package:panaderoso_pedidos/logic/shipping.dart';
import 'package:panaderoso_pedidos/models.dart';

void main() {
  group('Punto de salida', () {
    test('lo que se guarda para todos va aproximado, a menos de 1 km', () {
      const c = AppConfig(baseLat: 25.68437, baseLng: -100.31862);
      final m = c.toMap();
      expect(m['baseLat'], 25.68);
      expect(m['baseLng'], -100.32);
      expect(distanceMeters(25.68437, -100.31862, m['baseLat'] as double, m['baseLng'] as double), lessThan(1000));
      // Guardar otra vez lo aproximado no lo mueve.
      expect(AppConfig.fromMap(m).toMap()['baseLat'], 25.68);
      expect(const AppConfig().toMap()['baseLat'], isNull);
    });

    test('el dueño ve el exacto y el cliente el aproximado', () {
      final app = const AppConfig(baseLat: 25.68437, baseLng: -100.31862).toMap();
      final cliente = AppConfig.fromMap(app);
      final dueno = AppConfig.fromMap(app, start: const {'lat': 25.68437, 'lng': -100.31862});
      expect((cliente.baseLat, cliente.baseLng), (25.68, -100.32));
      expect((dueno.baseLat, dueno.baseLng), (25.68437, -100.31862));
    });
  });

  group('Casa en el mapa', () {
    bool falta(ShippingRules r, {double? base = 25.68, double? casa}) =>
        r.needsPin(baseLat: base, baseLng: base, homeLat: casa, homeLng: casa);

    test('hace falta si se cobra envío o hay zona de reparto', () {
      expect(falta(const ShippingRules(enabled: true)), isTrue);
      expect(falta(const ShippingRules(enabled: false, maxKm: 20)), isTrue);
      expect(falta(const ShippingRules(enabled: true), casa: 25.7), isFalse);
    });

    test('no hace falta sin cobro ni zona, o sin punto de salida', () {
      expect(falta(const ShippingRules(enabled: false)), isFalse);
      expect(falta(const ShippingRules(enabled: true), base: null), isFalse);
    });
  });
}
