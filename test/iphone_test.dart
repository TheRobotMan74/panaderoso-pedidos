import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:panaderoso_pedidos/firebase_options.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/services/device.dart';
import 'package:panaderoso_pedidos/services/updates.dart';
import 'package:panaderoso_pedidos/ui/customer/bear_secret.dart';
import 'package:panaderoso_pedidos/ui/iphone.dart';
import 'package:panaderoso_pedidos/ui/login_page.dart';
import 'package:panaderoso_pedidos/ui/menu_preview_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

void main() {
  // Con las letras de verdad: las de prueba son más anchas.
  setUpAll(() async {
    for (final (family, files) in const [
      ('Nunito', ['Nunito-Regular', 'Nunito-SemiBold', 'Nunito-Bold', 'Nunito-ExtraBold']),
      ('Fraunces', ['Fraunces-SemiBold', 'Fraunces-Bold']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(rootBundle.load('assets/fonts/$f.ttf'));
      }
      await loader.load();
    }
  });

  setUp(() => PackageInfo.setMockInitialValues(
      appName: 'Panaderoso',
      packageName: 'mx.panaderoso.pedidos',
      version: '1.1.0',
      buildNumber: '7',
      buildSignature: ''));

  final iphone = TargetPlatformVariant.only(TargetPlatform.iOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> pump(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      builder: (_, child) => IphoneTouches(child: child!),
      home: page,
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  group('La app de iPhone', () {
    testWidgets('usa los datos de Firebase de iPhone y no dice que es Android', (tester) async {
      expect(isIphoneApp, isTrue);
      expect(isAndroidApp, isFalse);
      expect(DefaultFirebaseOptions.current, DefaultFirebaseOptions.ios);
      expect(DefaultFirebaseOptions.ios.iosBundleId, 'mx.panaderoso.pedidos');
      final info = await Updates.appInfo();
      expect(info['ios'], isTrue);
      // Para el servidor de antes: que tampoco le pida una APK ni una mejora.
      expect(info['play'], isTrue);
      expect(info['version'], 0);
      expect(info['armado'], 7);
    }, variant: iphone);

    testWidgets('en Android todo sigue igual', (tester) async {
      expect(isIphoneApp, isFalse);
      expect(isAndroidApp, isTrue);
      expect(DefaultFirebaseOptions.current, DefaultFirebaseOptions.android);
      expect((await Updates.appInfo()).containsKey('ios'), isFalse);
      await pump(tester, const LoginPage());
      expect(find.text('Ver el menú sin cuenta'), findsNothing);
    }, variant: android);

    testWidgets('antes de entrar se puede ver el menú', (tester) async {
      await pump(tester, const LoginPage());
      expect(find.text('Ver el menú sin cuenta'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: iphone);
  });

  testWidgets('menú sin cuenta: panes, precios, y el botón para crear cuenta', (tester) async {
    bool? result;
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.push<bool>(
            context,
            MaterialPageRoute(
              builder: (_) => MenuPreviewPage(
                products: Stream.value(const [
                  Product(id: 'a', name: 'Chocolatín', description: 'Con chocolate', price: 45),
                  Product(id: 'b', name: 'Donas', price: 30, available: false),
                ]),
              ),
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Chocolatín'), findsOneWidget);
    expect(find.textContaining('45'), findsOneWidget);
    expect(find.textContaining('Agotado por ahora'), findsOneWidget);
    expect(find.textContaining('Sabores:'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Crear cuenta y pedir'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(result, isTrue);
  }, variant: iphone);

  testWidgets('menú sin cuenta: si falla, lo dice', (tester) async {
    await pump(tester, MenuPreviewPage(products: Stream.error('sin permiso')));
    expect(find.textContaining('No se pudo abrir el menú'), findsOneWidget);
  });

  group('Teclado del iPhone', () {
    Widget page(FocusNode focus) => Scaffold(
          body: Column(children: [
            TextField(focusNode: focus, keyboardType: TextInputType.number),
            const SizedBox(height: 200, child: Center(child: Text('fuera'))),
            TextFieldTapRegion(child: TextButton(onPressed: () {}, child: const Text('Mandar'))),
          ]),
        );

    testWidgets('se esconde al tocar fuera, pero no con el botón de mandar', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(tester, page(focus));
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.tap(find.text('Mandar'));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.tapAt(tester.getCenter(find.text('fuera')));
      await tester.pump();
      expect(focus.hasFocus, isFalse);
    }, variant: iphone);

    testWidgets('en Android se queda, como siempre', (tester) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(tester, page(focus));
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.tapAt(tester.getCenter(find.text('fuera')));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
    }, variant: android);
  });

  testWidgets('iPhone: agitar el celular saca al oso', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPanTheme(),
      home: const BearSecret(child: Scaffold(body: Text('menú'))),
    ));
    expect(find.byType(BearJokePopup), findsNothing);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage('panaderoso/agitar',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('agitado')), (_) {});
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(BearJokePopup), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  }, variant: iphone);
}
