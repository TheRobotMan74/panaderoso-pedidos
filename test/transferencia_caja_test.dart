import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/services/repo.dart';
import 'package:panaderoso_pedidos/ui/market/market_pos_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

// La caja del mercadito enseña los datos para transferir (los de Ajustes) cada vez
// que se cobra con transferencia.

/// Un dato en vivo como los manda Firestore: al que empieza a escuchar le llega lo de
/// ahorita, pero si ya había alguien escuchando, al segundo solo le llegan los cambios.
class _Live<T> {
  T? _value;
  bool _has = false;
  late final StreamController<T> _c = StreamController<T>.broadcast(onListen: () {
    if (_has) scheduleMicrotask(() => _c.add(_value as T));
  });

  Stream<T> get stream => _c.stream;

  set value(T v) {
    _value = v;
    _has = true;
    if (_c.hasListener) _c.add(v);
  }
}

class _FakeRepo implements Repo {
  final market = _Live<Market?>();
  final app = _Live<AppConfig>();

  @override
  Stream<Market?> openMarket() => market.stream;

  @override
  Stream<AppConfig> config() => app.stream;

  @override
  Stream<({List<MarketSale> sales, bool offline})> marketSales(String marketId) =>
      Stream.value((sales: const <MarketSale>[], offline: false));

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _choco = MarketItem(productId: 'choco', name: 'Chocolatín', price: 40, qty: 5);
const _sabado = Market(id: 'm1', date: '2026-12-26', place: 'Mercadito Cumbres', items: [_choco]);
const _hoy = Market(id: 'm2', date: '2026-12-30', place: 'Mercado de hoy', items: [_choco]);

const _conCuenta = AppConfig(bankName: 'Banco', clabe: '012180001234567890', accountHolder: 'Panadería');
const _clabe = '0121 8000 1234 5678 90';

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  Future<_FakeRepo> abrirCaja(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _FakeRepo();
    Repo.instance = repo;
    await tester.pumpWidget(MaterialApp(theme: buildPanTheme(), home: const MarketPosPage(asCaja: true)));
    return repo;
  }

  Future<void> cobrarConTransferencia(WidgetTester tester) async {
    await tester.tap(find.text('Chocolatín').first);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Cobrar'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Transferencia'));
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('sale la cuenta al cobrar con transferencia', (tester) async {
    final repo = await abrirCaja(tester);
    repo.app.value = _conCuenta;
    repo.market.value = _hoy;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await cobrarConTransferencia(tester);
    expect(find.text('Banco'), findsOneWidget);
    expect(find.text(_clabe), findsOneWidget);
    expect(find.text('A nombre de Panadería'), findsOneWidget);
    expect(find.textContaining('¿No sale tu cuenta?'), findsNothing);
  });

  testWidgets('sigue saliendo si se abre otro mercadito sin cerrar la app de la tablet', (tester) async {
    final repo = await abrirCaja(tester);
    repo.app.value = _conCuenta;
    repo.market.value = _sabado;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // La tablet no se enteró de que se cerró el pasado: del sábado brinca directo al de hoy.
    repo.market.value = _hoy;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Mercado de hoy'), findsOneWidget);
    await cobrarConTransferencia(tester);
    expect(find.text(_clabe), findsOneWidget);
  });

  testWidgets('sale también si el mercadito se cerró y luego se abrió el nuevo', (tester) async {
    final repo = await abrirCaja(tester);
    repo.app.value = _conCuenta;
    for (final m in [_sabado, null, _hoy]) {
      repo.market.value = m;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    await cobrarConTransferencia(tester);
    expect(find.text(_clabe), findsOneWidget);
  });

  testWidgets('sin cuenta dice dónde ponerla, y al ponerla sale sin cerrar el cobro', (tester) async {
    final repo = await abrirCaja(tester);
    repo.market.value = _hoy;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await cobrarConTransferencia(tester);
    // Todavía no llega lo de Ajustes, o llega con la CLABE vacía.
    expect(find.textContaining('Ajustes → Datos para transferencia'), findsOneWidget);
    repo.app.value = const AppConfig();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('Ajustes → Datos para transferencia'), findsOneWidget);

    repo.app.value = _conCuenta;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text(_clabe), findsOneWidget);
    expect(find.textContaining('Ajustes → Datos para transferencia'), findsNothing);
  });
}
