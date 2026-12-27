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

  test('los enlaces son los de la app en cada tienda', () {
    expect(
        AppStoreLink.googlePlay.url, 'https://play.google.com/store/apps/details?id=mx.panaderoso.pedidos');
    expect(AppStoreLink.appStore.url, 'https://apps.apple.com/mx/app/id6852731231');
  });

  testWidgets('en la app no sale ninguna invitación', (tester) async {
    await pump(tester);
    expect(find.byType(AppPromo), findsNothing);
    expect(find.text('Entrar'), findsOneWidget);
    // El Instagram sí sale, y se ve sin bajar.
    expect(tester.getBottomLeft(find.byType(InstagramPill)).dy, lessThan(780));
  });

  Finder apple() => find.bySemanticsLabel('Descárgalo en el App Store');
  Finder google() => find.bySemanticsLabel('Descargar en Google Play');

  for (final kind in AppPromoKind.values) {
    testWidgets('salen las dos tiendas en un renglón, la de Apple primero: ${kind.name}', (tester) async {
      await pump(tester, promo: kind);
      expect(find.text('Descarga la app gratis'), findsOneWidget);
      final a = tester.getRect(apple()), g = tester.getRect(google());
      expect(a.top, g.top);
      expect(a.height, g.height);
      expect(a.height, greaterThanOrEqualTo(40));
      expect(a.right, lessThan(g.left));
      expect(tester.getBottomLeft(find.text('Entrar')).dy, lessThan(780));
    });
  }

  testWidgets('iPhone en Safari: hasta el Instagram se ve sin bajar', (tester) async {
    await pump(tester, promo: AppPromoKind.phone, size: const Size(393, 659));
    expect(tester.getBottomLeft(find.text('¿Primera vez? Crea tu cuenta')).dy, lessThan(659));
    expect(tester.getBottomLeft(find.byType(InstagramPill)).dy, lessThanOrEqualTo(659));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('en un celular angosto van una abajo de la otra, sin hacerse chiquitas', (tester) async {
    await pump(tester, promo: AppPromoKind.phone, size: const Size(320, 568));
    final a = tester.getRect(apple()), g = tester.getRect(google());
    expect(a.bottom, lessThan(g.top));
    expect(a.height, greaterThanOrEqualTo(40));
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
