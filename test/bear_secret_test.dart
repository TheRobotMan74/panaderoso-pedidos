import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/bear_jokes.dart';
import 'package:panaderoso_pedidos/logic/shake.dart';
import 'package:panaderoso_pedidos/ui/customer/bear_secret.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

const _g = 9.80665;

/// Lecturas cada 20 ms (50 por segundo), como las pide la app.
bool _feed(ShakeDetector d, double Function(int ms) gForce, {required int fromMs, required int toMs}) {
  var shook = false;
  for (var ms = fromMs; ms <= toMs; ms += 20) {
    // Toda la fuerza en el eje z (da igual el eje: cuenta la fuerza total).
    if (d.add(0, 0, gForce(ms) * _g, ms)) shook = true;
  }
  return shook;
}

void main() {
  group('Agitar el celular', () {
    test('quieto en la mesa o en la mano no cuenta', () {
      final d = ShakeDetector();
      expect(_feed(d, (_) => 1.0, fromMs: 0, toMs: 10000), isFalse);
      expect(_feed(d, (ms) => 1 + 0.05 * math.sin(ms / 50), fromMs: 10000, toMs: 20000), isFalse);
    });

    test('un golpe suelto (un tope, dejarlo en la mesa) no cuenta', () {
      final d = ShakeDetector();
      expect(_feed(d, (ms) => ms >= 500 && ms < 560 ? 3.5 : 1.0, fromMs: 0, toMs: 3000), isFalse);
      // Dos golpes separados tampoco.
      expect(
          _feed(d, (ms) => (ms >= 3500 && ms < 3540) || (ms >= 4500 && ms < 4540) ? 3 : 1.0,
              fromMs: 3000, toMs: 6000),
          isFalse);
    });

    test('caminar con el celular en la mano no cuenta', () {
      final d = ShakeDetector();
      // Pasos: ~2 por segundo con jalones de 1.5 g.
      expect(
          _feed(d, (ms) => 1 + 0.5 * math.max(0, math.sin(ms / 1000 * 2 * math.pi * 2)),
              fromMs: 0, toMs: 15000),
          isFalse);
    });

    test('agitarlo con ganas sí cuenta, en menos de un segundo', () {
      final d = ShakeDetector();
      int? at;
      // De ida y vuelta 3 veces por segundo: un jalón fuerte en cada cambio de dirección.
      for (var ms = 0; ms <= 3000 && at == null; ms += 20) {
        final g = 1 + 2.2 * math.sin(ms / 1000 * 2 * math.pi * 3).abs();
        if (d.add(g * 0.6 * _g, 0, g * 0.8 * _g, ms)) at = ms;
      }
      expect(at, isNotNull);
      expect(at!, lessThan(1000));
    });

    test('después de contar una vez, empieza de cero', () {
      final d = ShakeDetector();
      double shake(int ms) => 1 + 2.2 * math.sin(ms / 1000 * 2 * math.pi * 3).abs();
      expect(_feed(d, shake, fromMs: 0, toMs: 700), isTrue);
      d.reset();
      expect(_feed(d, (_) => 1.0, fromMs: 700, toMs: 3000), isFalse);
    });

    test('lecturas raras del sensor no truenan', () {
      final d = ShakeDetector();
      expect(d.add(double.nan, 0, 0, 0), isFalse);
      expect(d.add(double.infinity, 0, 0, 20), isFalse);
    });
  });

  group('Chistes del oso', () {
    test('hay unos 20, completos y sin repetir', () {
      expect(bearJokes.length, greaterThanOrEqualTo(20));
      expect(bearJokes.map((j) => j.setup).toSet().length, bearJokes.length);
      for (final j in bearJokes) {
        expect(j.setup.trim(), isNotEmpty);
        expect(j.punch.trim(), isNotEmpty);
      }
    });

    test('salen todos antes de repetir, y nunca dos iguales seguidos', () {
      final deck = JokeDeck(random: math.Random(7));
      final firstRound = [for (var i = 0; i < bearJokes.length; i++) deck.next()];
      expect(firstRound.toSet().length, bearJokes.length);
      BearJoke? last = firstRound.last;
      for (var i = 0; i < bearJokes.length * 5; i++) {
        final j = deck.next();
        expect(identical(j, last), isFalse);
        last = j;
      }
    });
  });

  group('Secreto del oso en pantalla', () {
    final key = GlobalKey<BearSecretState>();
    Widget app() => MaterialApp(
          theme: buildPanTheme(),
          home: BearSecret(
            key: key,
            useSensor: false,
            child: const Scaffold(body: Center(child: Text('Menú'))),
          ),
        );

    Future<void> taps(WidgetTester tester, int n) async {
      for (var i = 0; i < n; i++) {
        key.currentState!.tap();
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    testWidgets('6 toques no hacen nada; el 7.º saca al oso con su chiste', (tester) async {
      await tester.pumpWidget(app());
      await taps(tester, 6);
      expect(find.byType(BearJokePopup), findsNothing);

      // Si se tarda mucho entre toques, vuelve a empezar la cuenta.
      await tester.pump(const Duration(seconds: 2));
      await taps(tester, 1);
      expect(find.byType(BearJokePopup), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      await taps(tester, BearSecretState.tapsNeeded);
      expect(find.byType(BearJokePopup), findsOneWidget);
      expect(find.text('¡Encontraste el secreto del oso! 🎉'), findsOneWidget);

      final popup = tester.widget<BearJokePopup>(find.byType(BearJokePopup));
      expect(find.text(popup.joke.setup), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Después del remate se va solo.
      await tester.pump(BearJokePopup.punchDelay);
      await tester.pump(BearJokePopup.stay(first: true));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(BearJokePopup), findsNothing);

      // La segunda vez ya no dice "Encontraste el secreto".
      await taps(tester, BearSecretState.tapsNeeded);
      expect(find.byType(BearJokePopup), findsOneWidget);
      expect(find.text('¡Encontraste el secreto del oso! 🎉'), findsNothing);

      // Tocar en cualquier lado lo cierra.
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(const Offset(20, 80));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(BearJokePopup), findsNothing);
    });

    testWidgets('tocar al oso cuenta otro chiste', (tester) async {
      await tester.pumpWidget(app());
      key.currentState!.reveal(fromTaps: true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final before = tester.widget<BearJokePopup>(find.byType(BearJokePopup)).joke;
      expect(find.text(before.setup), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Oso de Panaderoso. Toca para otro chiste'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(before.setup), findsNothing);
      expect(find.byType(BearJokePopup), findsOneWidget);

      await tester.pump(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(BearJokePopup), findsNothing);
    });

    testWidgets('no sale si hay otra pantalla encima', (tester) async {
      await tester.pumpWidget(app());
      Navigator.of(key.currentContext!).push(MaterialPageRoute(builder: (_) => const Scaffold()));
      await tester.pump(const Duration(seconds: 1));
      key.currentState!.reveal(fromTaps: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(BearJokePopup, skipOffstage: false), findsNothing);
    });

    testWidgets('en un celular chico cabe sin errores', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      key.currentState!.reveal(fromTaps: true);
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 20));
    });
  });
}
