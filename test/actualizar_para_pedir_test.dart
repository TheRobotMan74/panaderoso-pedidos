import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/app_version.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/services/app_code.dart';
import 'package:panaderoso_pedidos/services/update_gate.dart';
import 'package:panaderoso_pedidos/services/updates.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/ui/update_gate_widgets.dart';

Widget _app(Widget child, {double width = 360}) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: Center(child: SizedBox(width: width, child: child)),
      ),
    );

void main() {
  // El mismo version.json que deja la acción de GitHub: APK 90 y la 85 todavía en Play.
  const latest = LatestAndroid(apk: 90, codeByApk: {85: 1000, 90: 2000});

  AndroidUpdate need(int code, int installed, {bool play = false}) =>
      androidUpdateNeeded(code: code, installed: installed, fromPlay: play, latest: latest);

  group('Pedir solo con la app al día', () {
    test('lee el version.json de GitHub', () {
      final l = LatestAndroid.fromJson({
        'apk': 90,
        'mejoras': {'85': 1000, '90': 2000, 'x': 5},
      })!;
      expect(l.apk, 90);
      expect(l.codeByApk, {85: 1000, 90: 2000});
      expect(LatestAndroid.fromJson({'apk': 0}), isNull);
      expect(LatestAndroid.fromJson('nada'), isNull);
      expect(LatestAndroid.fromJson({'apk': 85})!.codeByApk, isEmpty);
    });

    // Las mismas cuentas que functions/version.js (faltaActualizar).
    test('APK de GitHub vieja: le falta la APK nueva', () {
      expect(need(1000, 85), AndroidUpdate.apk);
    });

    test('Google Play: solo se le pide la última mejora de la APK que tiene', () {
      expect(need(1000, 85, play: true), AndroidUpdate.none);
      expect(need(999, 85, play: true), AndroidUpdate.patch);
    });

    test('con la APK nueva le falta la mejora hasta que cierra y abre', () {
      expect(need(1500, 90), AndroidUpdate.patch);
      expect(need(2000, 90), AndroidUpdate.none);
      expect(need(2100, 90), AndroidUpdate.none);
    });

    test('versión de prueba o APK que no está en la lista: no se bloquea', () {
      expect(need(0, 0), AndroidUpdate.none);
      expect(need(0, 120), AndroidUpdate.none);
    });

    test('versión web: recargar si la publicada es más nueva', () {
      expect(parseWebCode({'codigo': 20}), 20);
      expect(parseWebCode({'codigo': 0}), isNull);
      expect(parseWebCode('<html>'), isNull);
      expect(webNeedsReload(code: 10, latest: 20), isTrue);
      expect(webNeedsReload(code: 20, latest: 20), isFalse);
      expect(webNeedsReload(code: 10, latest: null), isFalse);
    });

    test('el sello del código se queda en 0 en el repositorio (lo pone la acción)', () {
      expect(kAppCode, 0);
    });

    test('en Ajustes viene prendido y se puede apagar', () {
      expect(const AppConfig().forceUpdate, isTrue);
      expect(AppConfig.fromMap(null).forceUpdate, isTrue);
      final off = AppConfig.fromMap(const {'forzarActualizar': false});
      expect(off.forceUpdate, isFalse);
      expect(off.toMap()['forzarActualizar'], isFalse);
      expect(AppConfig.fromMap(off.toMap()).forceUpdate, isFalse);
    });

    test('la app le dice al servidor qué versión trae', () async {
      final info = await Updates.appInfo();
      expect(info['codigo'], kAppCode);
      expect(info.containsKey('version'), isTrue);
      expect(info['play'], isFalse);
    });

    test('al programar y en las pruebas nunca bloquea', () async {
      final gate = UpdateGate.instance;
      await gate.check();
      await gate.serverSaysUpdate('mejora');
      expect(gate.state, UpdateGateState.ok);
      expect(gate.blocks, isFalse);
      expect(mustUpdateToOrder(forced: true), isFalse);
    });

    test('textos: dice que es para pedir solo si el dueño lo exige', () {
      expect(updateBannerText(UpdateGateState.restart, forced: true),
          '¡La versión nueva ya está lista! Cierra la app y vuelve a abrirla para poder pedir.');
      expect(updateBannerText(UpdateGateState.restart, forced: false),
          '¡La versión nueva ya está lista! Cierra la app y vuelve a abrirla.');
      expect(updateBannerText(UpdateGateState.apk, forced: true, apkNumber: 90),
          'Hay una versión nueva (v90). Bájala para poder pedir. Tu cuenta y tus pedidos se quedan igual.');
      expect(updateBannerText(UpdateGateState.reload, forced: true),
          'Hay una versión nueva de Panaderoso. Toca «Actualizar» para poder pedir. Tarda un segundo.');
    });

    for (final s in [
      UpdateGateState.downloading,
      UpdateGateState.restart,
      UpdateGateState.apk,
      UpdateGateState.reload,
      UpdateGateState.stuck,
    ]) {
      testWidgets('en lugar de "Hacer pedido" sale el botón para actualizar (${s.name})', (tester) async {
        final gate = UpdateGate.instance
          ..debugShow(s, apk: s == UpdateGateState.apk ? NewApk(90, Updates.apkUrl(90)) : null);
        addTearDown(() => gate.debugShow(UpdateGateState.ok));
        expect(gate.blocks, isTrue);
        expect(mustUpdateToOrder(forced: true), isTrue);
        expect(mustUpdateToOrder(forced: false), isFalse);
        for (final width in [320.0, 700.0]) {
          await tester.pumpWidget(_app(const UpdateRequiredCard(), width: width));
          expect(find.text('Actualiza la app para pedir'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(_app(const UpdateBanner(forced: true), width: width));
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.takeException(), isNull);
        }
      });
    }

    testWidgets('al día no sale ningún aviso', (tester) async {
      UpdateGate.instance.debugShow(UpdateGateState.ok);
      await tester.pumpWidget(_app(const UpdateBanner(forced: true)));
      expect(find.textContaining('versión nueva'), findsNothing);
    });
  });
}
