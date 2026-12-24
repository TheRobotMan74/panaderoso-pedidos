import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/ui/instagram.dart';
import 'package:panaderoso_pedidos/ui/login_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/web/app_promo.dart';

void main() {
  // Con las letras de verdad: las de prueba son más anchas y todo ocuparía más renglones.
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

  Future<void> pump(
    WidgetTester tester, {
    AppPromoKind? promo,
    Size size = const Size(390, 780),
    double letra = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPanTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letra)),
          child: child!,
        ),
        home: LoginPage(promo: promo),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  test('el enlace es el de la app en Google Play', () {
    expect(playStoreUrl.toString(), 'https://play.google.com/store/apps/details?id=mx.panaderoso.pedidos');
  });

  testWidgets('en la app de Android no sale ninguna invitación', (tester) async {
    await pump(tester);
    expect(find.byType(AppPromo), findsNothing);
    expect(find.text('Entrar'), findsOneWidget);
    // El Instagram sí sale, y se ve sin bajar.
    expect(tester.getBottomLeft(find.byType(InstagramPill)).dy, lessThan(780));
  });

  testWidgets('Android: Google Play, y el botón de entrar sigue a la vista', (tester) async {
    await pump(tester, promo: AppPromoKind.android);
    expect(find.text('Baja la app'), findsOneWidget);
    expect(find.bySemanticsLabel('Descargar en Google Play'), findsOneWidget);
    expect(find.text('Ver cómo'), findsNothing);
    expect(tester.getBottomLeft(find.text('Entrar')).dy, lessThan(780));
  });

  testWidgets('iPhone en Safari: hasta el Instagram se ve sin bajar', (tester) async {
    await pump(tester, promo: AppPromoKind.iphone, size: const Size(393, 659));
    expect(tester.getBottomLeft(find.text('¿Primera vez? Crea tu cuenta')).dy, lessThan(659));
    expect(tester.getBottomLeft(find.byType(InstagramPill)).dy, lessThanOrEqualTo(659));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('iPhone: pasos para la pantalla de inicio, sin Google Play', (tester) async {
    await pump(tester, promo: AppPromoKind.iphone);
    expect(find.bySemanticsLabel('Descargar en Google Play'), findsNothing);
    await tester.tap(find.text('Ver cómo'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Toca Compartir'), findsOneWidget);
    expect(find.text('Elige «Agregar a pantalla de inicio»'), findsOneWidget);
    expect(find.text('Abre Safari en tu iPhone'), findsNothing);
    await tester.ensureVisible(find.text('Entendido'));
    await tester.tap(find.text('Entendido'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Toca Compartir'), findsNothing);
  });

  testWidgets('compu: las dos, y los pasos empiezan por abrir Safari en el iPhone', (tester) async {
    await pump(tester, promo: AppPromoKind.computer, size: const Size(1280, 720));
    expect(find.text('En tu Android'), findsOneWidget);
    expect(find.text('En tu iPhone'), findsOneWidget);
    await tester.tap(find.text('Ver cómo'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Abre Safari en tu iPhone'), findsOneWidget);
  });

  testWidgets('dentro de Instagram los pasos empiezan por pasarla a Safari', (tester) async {
    await pump(tester, promo: AppPromoKind.iphone);
    showIphoneSteps(tester.element(find.byType(AppPromo)), inAppBrowser: true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Abre esta página en Safari'), findsOneWidget);
  });

  // Celular angosto y letra grande: nada se sale (un desborde truena la prueba).
  for (final kind in AppPromoKind.values) {
    testWidgets('cabe en 320 de ancho y con letra grande: ${kind.name}', (tester) async {
      await pump(tester, promo: kind, size: const Size(320, 568));
      expect(find.byType(AppPromo), findsOneWidget);
      await pump(tester, promo: kind, size: const Size(360, 740), letra: 1.6);
      expect(find.byType(AppPromo), findsOneWidget);
    });
  }
}
