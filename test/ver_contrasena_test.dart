import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/ui/login_page.dart';
import 'package:panaderoso_pedidos/ui/password_field.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

void main() {
  final controller = TextEditingController(text: 'pan123');

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
        theme: buildPanTheme(),
        home:
            Scaffold(body: Center(child: SizedBox(width: 320, child: PasswordField(controller: controller)))),
      ));

  bool tapada(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).obscureText;
  final ojito = find.byKey(const ValueKey('ver-contrasena'));

  testWidgets('empieza tapada, con el ojito a la derecha', (tester) async {
    await pump(tester);
    expect(tapada(tester), isTrue);
    expect(find.byIcon(Icons.visibility_rounded), findsOneWidget);
    expect(find.bySemanticsLabel('Ver contraseña'), findsOneWidget);
  });

  testWidgets('mantener presionado la muestra y al soltar se tapa', (tester) async {
    await pump(tester);
    final dedo = await tester.startGesture(tester.getCenter(ojito));
    await tester.pump();
    expect(tapada(tester), isFalse);
    expect(find.byIcon(Icons.visibility_off_rounded), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(tapada(tester), isFalse);
    await dedo.up();
    await tester.pump();
    expect(tapada(tester), isTrue);
    // Mantener presionado no cuenta como toque: no se queda visible después.
    await tester.pump(const Duration(seconds: 1));
    expect(tapada(tester), isTrue);
    // Y el campo no saca su menú de Pegar/Seleccionar todo.
    expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
  });

  testWidgets('un toque rápido la deja visible y otro la tapa', (tester) async {
    await pump(tester);
    await tester.tap(ojito);
    await tester.pump();
    expect(tapada(tester), isFalse);
    expect(find.bySemanticsLabel('Ocultar contraseña'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(tapada(tester), isFalse);
    await tester.tap(ojito);
    await tester.pump();
    expect(tapada(tester), isTrue);
  });

  testWidgets('si el dedo se sale del ojito, se vuelve a tapar', (tester) async {
    await pump(tester);
    final dedo = await tester.startGesture(tester.getCenter(ojito));
    await tester.pump();
    expect(tapada(tester), isFalse);
    await dedo.cancel();
    await tester.pump();
    expect(tapada(tester), isTrue);
  });

  testWidgets('el teclado no aprende la contraseña', (tester) async {
    await pump(tester);
    final campo = tester.widget<TextField>(find.byType(TextField));
    expect(campo.enableSuggestions, isFalse);
    expect(campo.autocorrect, isFalse);
  });

  testWidgets('el ojito sale al entrar y al crear cuenta', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildPanTheme(), home: const LoginPage()));
    await tester.pump(const Duration(seconds: 1));
    expect(ojito, findsOneWidget);
    await tester.tap(find.text('¿Primera vez? Crea tu cuenta'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Crear cuenta'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'mipan2026');
    await tester.tap(ojito);
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).last).obscureText, isFalse);
  });
}
