import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/account.dart';
import 'package:panaderoso_pedidos/logic/customers.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/account/account_gates.dart';
import 'package:panaderoso_pedidos/ui/chat/chat_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

Widget _app(Widget child) => MaterialApp(theme: buildPanTheme(), home: child);

Widget _box(Widget child) => _app(Scaffold(body: Center(child: SizedBox(width: 360, child: child))));

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('Confirmar el correo', () {
    final antes = DateTime.utc(2026, 12, 11, 23);
    final despues = DateTime.utc(2026, 12, 12, 6, 0, 1);

    test('solo las cuentas nuevas de clientes que no lo han confirmado', () {
      expect(needsEmailVerification(role: Role.cliente, emailVerified: false, createdAt: despues), isTrue);
      // Ya lo confirmó.
      expect(needsEmailVerification(role: Role.cliente, emailVerified: true, createdAt: despues), isFalse);
      // Cuenta de antes: ya era cliente.
      expect(needsEmailVerification(role: Role.cliente, emailVerified: false, createdAt: antes), isFalse);
      // El dueño y la caja del mercadito nunca.
      expect(needsEmailVerification(role: Role.dueno, emailVerified: false, createdAt: despues), isFalse);
      expect(needsEmailVerification(role: Role.caja, emailVerified: false, createdAt: despues), isFalse);
    });

    test('la marca del servidor manda, aunque no se sepa cuándo se creó', () {
      expect(needsEmailVerification(role: Role.cliente, emailVerified: false, marked: true), isTrue);
      expect(needsEmailVerification(role: Role.cliente, emailVerified: true, marked: true), isFalse);
      expect(needsEmailVerification(role: Role.cliente, emailVerified: false), isFalse);
    });

    test('la fecha de corte es la medianoche del 12 de diciembre en Monterrey (igual que el servidor)', () {
      expect(verifyEmailSince, DateTime.utc(2026, 12, 12, 6));
      // Una hora local (UTC-6) también se compara bien.
      final localJusto = DateTime.utc(2026, 12, 12, 6).toLocal();
      expect(needsEmailVerification(role: Role.cliente, emailVerified: false, createdAt: localJusto), isTrue);
    });

    test('lee la marca, el bloqueo y el contador desde Firestore', () {
      final u = AppUser.fromMap('u1', {
        'name': 'Ana',
        'phone': '',
        'address': '',
        'bloqueado': true,
        'correoPorConfirmar': true,
      });
      expect(u.blocked, isTrue);
      expect(u.emailPending, isTrue);
      final viejo = AppUser.fromMap('u2', {'name': 'Beto'});
      expect(viejo.blocked, isFalse);
      expect(viejo.emailPending, isFalse);

      final t = ChatThread.fromMap('u1', {'seguidos': 7, 'bloqueado': true});
      expect(t.customerStreak, 7);
      expect(t.blocked, isTrue);
      expect(ChatThread.fromMap('u2', {}).customerStreak, 0);
    });
  });

  group('Límite de mensajes seguidos', () {
    ChatThread t(int n) => ChatThread(customerId: 'u1', customerStreak: n);

    test('10 seguidos y ya no puede hasta que le contesten', () {
      expect(maxChatStreak, 10);
      expect(chatMessagesLeft(null), 10);
      expect(chatMessagesLeft(t(0)), 10);
      expect(chatMessagesLeft(t(9)), 1);
      expect(chatLimitReached(t(9)), isFalse);
      expect(chatLimitReached(t(10)), isTrue);
      expect(chatMessagesLeft(t(12)), 0);
    });

    test('le avisa cuando le quedan pocos', () {
      expect(chatLeftHint(t(0)), isNull);
      expect(chatLeftHint(t(6)), isNull);
      expect(chatLeftHint(t(7)), contains('3 mensajes más'));
      expect(chatLeftHint(t(9)), contains('1 mensaje más'));
      expect(chatLeftHint(t(10)), isNull);
    });

    testWidgets('al llegar al límite sale el aviso con "Llamar"', (tester) async {
      await tester.pumpWidget(_box(const ChatLimitNotice(phone: '8129332077')));
      expect(find.text('Ya mandaste 10 mensajes seguidos'), findsOneWidget);
      expect(find.textContaining('Cuando te contesten'), findsOneWidget);
      expect(find.text('Llamar'), findsOneWidget);
    });

    testWidgets('el dueño ve que lo bloqueó y puede desbloquear', (tester) async {
      var tapped = false;
      await tester.pumpWidget(_box(ChatBlockedBanner(name: 'Pepe Troll', onUnblock: () => tapped = true)));
      expect(find.textContaining('Bloqueaste a Pepe'), findsOneWidget);
      await tester.tap(find.text('Desbloquear'));
      expect(tapped, isTrue);
    });
  });

  group('Clientes bloqueados', () {
    test('Clientes sabe quién está bloqueado y quién no ha confirmado su correo', () {
      final list = summarizeCustomers([
        const AppUser(uid: 'a', name: 'Ana', phone: '', address: 'x', blocked: true),
        const AppUser(uid: 'b', name: 'Beto', phone: '', address: 'y', emailPending: true),
        const AppUser(uid: 'c', name: 'Caro', phone: '', address: 'z'),
      ], const []);
      final byUid = {for (final c in list) c.uid: c};
      expect(byUid['a']!.blocked, isTrue);
      expect(byUid['b']!.emailPending, isTrue);
      expect(byUid['c']!.blocked || byUid['c']!.emailPending, isFalse);
    });

    test('el aviso antes de bloquear dice qué pasa', () {
      final t = blockExplanation('Pepe');
      expect(t, startsWith('Pepe ya no podrá hacer pedidos, mandarte mensajes'));
      expect(t, contains('cancélalo tú en Pedidos'));
      expect(t, contains('Clientes → 🚫 Bloqueados'));
      expect(blockExplanation(''), startsWith('Este cliente'));
    });

    testWidgets('la cuenta bloqueada ve qué pasa y puede cerrar sesión', (tester) async {
      await tester.pumpWidget(_app(const BlockedPage(helpPhone: '8129332077')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Esta cuenta está bloqueada'), findsOneWidget);
      expect(find.text('Cerrar sesión'), findsOneWidget);
      expect(find.text('Escribir por WhatsApp'), findsOneWidget);
      expect(find.text('Borrar mi cuenta'), findsOneWidget);
    });
  });

  group('Pantalla "Confirma tu correo"', () {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('manda el correo sola la primera vez y espera a que lo confirme', (tester) async {
      var sends = 0;
      var checks = 0;
      var verified = false;
      var done = false;
      Widget page() => VerifyEmailPage(
            email: 'ana@correo.com',
            helpPhone: '8129332077',
            check: () async {
              checks++;
              return verified;
            },
            send: () async {
              sends++;
              return VerifySend.sent;
            },
            onVerified: () => done = true,
            pollEvery: null,
          );
      await tester.pumpWidget(_app(page()));
      await settle(tester);
      expect(checks, 1);
      expect(sends, 1);
      expect(find.text('Confirma tu correo'), findsOneWidget);
      expect(find.text('ana@correo.com', findRichText: true), findsNothing);
      expect(find.textContaining('ana@correo.com', findRichText: true), findsOneWidget);
      // Después de mandar, hay que esperar un minuto para pedir otro.
      expect(find.textContaining('Mandar otra vez en'), findsOneWidget);

      // Toca "Ya lo confirmé" sin haberlo confirmado: le dice qué hacer.
      await tester.tap(find.text('Ya lo confirmé'));
      await settle(tester);
      expect(find.textContaining('Todavía no se ve confirmado'), findsOneWidget);
      expect(done, isFalse);

      // Ya tocó el enlace.
      verified = true;
      await tester.tap(find.text('Ya lo confirmé'));
      await settle(tester);
      expect(done, isTrue);

      // Si vuelve a salir la pantalla (otra vez en esta sesión) no manda otro correo solo.
      done = false;
      verified = false;
      await tester.pumpWidget(_app(const SizedBox()));
      await tester.pumpWidget(_app(page()));
      await settle(tester);
      expect(sends, 1);
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('si ya lo había confirmado pasa directo, sin mandar correo', (tester) async {
      var sends = 0;
      var done = false;
      await tester.pumpWidget(_app(VerifyEmailPage(
        email: 'beto@correo.com',
        helpPhone: '8129332077',
        check: () async => true,
        send: () async {
          sends++;
          return VerifySend.sent;
        },
        onVerified: () => done = true,
        pollEvery: null,
      )));
      await settle(tester);
      expect(done, isTrue);
      expect(sends, 0);
    });

    testWidgets('si ya se mandaron varios, le dice que revise su correo', (tester) async {
      await tester.pumpWidget(_app(VerifyEmailPage(
        email: 'caro@correo.com',
        helpPhone: '8129332077',
        check: () async => false,
        send: () async => VerifySend.wait,
        onVerified: () {},
        pollEvery: null,
      )));
      await settle(tester);
      expect(find.textContaining('Ya te mandamos varios correos'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    });

    testWidgets('si no se pudo mandar, lo dice y deja intentar otra vez', (tester) async {
      var sends = 0;
      await tester.pumpWidget(_app(VerifyEmailPage(
        email: 'dani@correo.com',
        helpPhone: '8129332077',
        check: () async => false,
        send: () async {
          sends++;
          throw Exception('sin internet');
        },
        onVerified: () {},
        pollEvery: null,
      )));
      await settle(tester);
      expect(find.textContaining('No se pudo mandar el correo'), findsOneWidget);
      await tester.tap(find.text('Mandar el correo otra vez'));
      await settle(tester);
      expect(sends, 2);
    });

    testWidgets('se ve bien en un celular chico', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(VerifyEmailPage(
        email: 'un.correo.bastante.largo@algun-dominio.com.mx',
        helpPhone: '8129332077',
        check: () async => false,
        send: () async => VerifySend.sent,
        onVerified: () {},
        autoSend: false,
        pollEvery: null,
      )));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView), const Offset(0, -800));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Escribí mal mi correo'), findsOneWidget);
    });
  });
}
