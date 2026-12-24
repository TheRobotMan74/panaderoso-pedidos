import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/chat.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/chat/chat_inbox_page.dart';
import 'package:panaderoso_pedidos/ui/chat/chat_page.dart';
import 'package:panaderoso_pedidos/ui/customer/contact_card.dart';
import 'package:panaderoso_pedidos/ui/customer/customer_home.dart' show ChatButtonView;
import 'package:panaderoso_pedidos/ui/theme.dart';

final _now = DateTime(2026, 11, 28, 21, 30);

ChatMessage _m(String id, bool owner, String text, DateTime? at, {bool pending = false}) =>
    ChatMessage(id: id, fromOwner: owner, text: text, at: at, pending: pending);

Widget _app(Widget child, {double width = 360, double height = 700}) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: Center(child: SizedBox(width: width, height: height, child: child)),
      ),
    );

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('Chat: horas y días', () {
    test('en la bandeja: hora si es de hoy, "Ayer", día de la semana o fecha', () {
      expect(chatListTime(DateTime(2026, 11, 28, 9, 5), _now), chatClock(DateTime(2026, 11, 28, 9, 5)));
      expect(chatListTime(DateTime(2026, 11, 27, 23, 0), _now), 'Ayer');
      expect(chatListTime(DateTime(2026, 11, 24, 10), _now), 'martes');
      expect(chatListTime(DateTime(2026, 11, 2, 10), _now), '2 nov');
      expect(chatListTime(DateTime(2025, 12, 31, 10), _now), '31 dic 2025');
    });

    test('separadores de día en la conversación', () {
      expect(chatDayHeader(DateTime(2026, 11, 28, 1), _now), 'Hoy');
      expect(chatDayHeader(DateTime(2026, 11, 27, 22), _now), 'Ayer');
      expect(chatDayHeader(DateTime(2026, 11, 26, 8), _now), 'Jueves 26 de noviembre');
      expect(chatDayHeader(DateTime(2025, 3, 1, 8), _now), '1 de marzo de 2025');
    });
  });

  group('Chat: conversación', () {
    test('ordena, pone un separador por día y junta las tandas del mismo lado', () {
      final rows = chatRows([
        _m('c', true, 'Claro que sí', DateTime(2026, 11, 28, 9, 2)),
        _m('a', false, 'Hola', DateTime(2026, 11, 27, 20, 0)),
        _m('b1', false, '¿Tienen pan?', DateTime(2026, 11, 28, 9, 0)),
        _m('b2', false, 'Para hoy', DateTime(2026, 11, 28, 9, 1)),
        _m('p', false, 'Gracias', null, pending: true),
      ], _now);
      final labels = [
        for (final r in rows)
          switch (r) {
            ChatDayRow(:final label) => '[$label]',
            ChatMessageRow(:final message) => message.id,
          },
      ];
      expect(labels, ['[Ayer]', 'a', '[Hoy]', 'b1', 'b2', 'c', 'p']);
      final b1 = rows[3] as ChatMessageRow, b2 = rows[4] as ChatMessageRow;
      expect(b1.first, isTrue);
      expect(b1.last, isFalse);
      expect(b2.first, isFalse);
      expect(b2.last, isTrue);
      expect((rows[5] as ChatMessageRow).first, isTrue);
      // El que no se ha subido (sin hora) queda al final, como "ahorita".
      expect((rows.last as ChatMessageRow).message.pending, isTrue);
    });

    test('vista previa de la bandeja', () {
      const t = ChatThread(customerId: 'u', lastText: 'Ahorita\n te confirmo', lastFromOwner: true);
      expect(chatPreview(t, forOwner: true), 'Tú: Ahorita te confirmo');
      expect(chatPreview(t, forOwner: false), 'Ahorita te confirmo');
    });

    test('numeritos de no leídos', () {
      final list = [
        const ChatThread(customerId: 'a', unreadOwner: 3, unreadCustomer: 0),
        const ChatThread(customerId: 'b', unreadOwner: 0, unreadCustomer: 2),
        const ChatThread(customerId: 'c', unreadOwner: 1),
      ];
      expect(chatsWithUnread(list), 2);
      expect(unreadFor(list[1], asOwner: false), 2);
      expect(unreadFor(null, asOwner: true), 0);
    });

    test('la bandeja va de la más reciente a la más vieja', () {
      final list = sortedChats([
        ChatThread(customerId: 'viejo', lastText: 'a', lastAt: DateTime(2026, 11, 20)),
        ChatThread(customerId: 'nuevo', lastText: 'b', lastAt: DateTime(2026, 11, 28)),
        const ChatThread(customerId: 'vacio'),
      ]);
      expect(list.map((t) => t.customerId), ['nuevo', 'viejo']);
    });

    test('"Visto" solo si el otro leyó después del mensaje', () {
      final m = _m('x', false, 'Hola', DateTime(2026, 11, 28, 9));
      expect(
          seenByOther(m, ChatThread(customerId: 'u', ownerReadAt: DateTime(2026, 11, 28, 9, 5)),
              asOwner: false),
          isTrue);
      expect(
          seenByOther(m, ChatThread(customerId: 'u', ownerReadAt: DateTime(2026, 11, 28, 8)), asOwner: false),
          isFalse);
      expect(seenByOther(m, null, asOwner: false), isFalse);
      final pending = _m('y', false, 'Hola', null, pending: true);
      expect(seenByOther(pending, ChatThread(customerId: 'u', ownerReadAt: _now), asOwner: false), isFalse);
    });

    test('el texto se limpia y no pasa del límite', () {
      expect(cleanChatText('   '), isNull);
      expect(cleanChatText('  hola  '), 'hola');
      expect(cleanChatText('a' * 1500)!.length, maxChatLength);
      for (final s in [...chatStarters, ...ownerQuickReplies]) {
        expect(s.length, lessThanOrEqualTo(maxChatLength));
      }
    });

    test('buscar sin acentos ni mayúsculas', () {
      const t = ChatThread(customerId: 'u', customerName: 'María José', phone: '81 1234 5678');
      expect(chatMatches(t, 'maria'), isTrue);
      expect(chatMatches(t, 'JOSÉ'), isTrue);
      expect(chatMatches(t, '1234'), isTrue);
      expect(chatMatches(t, 'pedro'), isFalse);
      expect(chatMatches(t, ''), isTrue);
    });

    test('se lee lo que guarda Firestore', () {
      final t = ChatThread.fromMap('u1', {
        'customerName': 'Ana',
        'lastText': 'Hola',
        'lastFrom': 'dueno',
        'lastAt': DateTime(2026, 11, 28),
        'unreadOwner': 2,
      });
      expect(t.customerId, 'u1');
      expect(t.lastFromOwner, isTrue);
      expect(t.unreadOwner, 2);
      expect(t.unreadCustomer, 0);
      final m = ChatMessage.fromMap('m1', {'from': 'cliente', 'text': 'Hola', 'at': null}, pending: true);
      expect(m.fromOwner, isFalse);
      expect(m.pending, isTrue);
    });
  });

  group('Chat: pantallas', () {
    for (final width in [320.0, 412.0, 900.0]) {
      testWidgets('conversación sin errores a ${width.toInt()} de ancho', (tester) async {
        await tester.pumpWidget(_app(
          ChatConversation(
            messages: [
              _m('1', false, '¿Tienen chocolatines para mañana?', DateTime(2026, 11, 28, 9)),
              _m('2', true, '¡Claro que sí! 🐻 ¿Cuántos te aparto?', DateTime(2026, 11, 28, 9, 3)),
              _m('3', false, 'Unos 6 por favor ' * 8, DateTime(2026, 11, 28, 9, 4)),
              _m('4', false, 'Gracias', null, pending: true),
            ],
            thread: ChatThread(customerId: 'u', ownerReadAt: DateTime(2026, 11, 28, 9, 5)),
            asOwner: false,
            now: _now,
            empty: const SizedBox(),
          ),
          width: width,
        ));
        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('¡Claro que sí! 🐻 ¿Cuántos te aparto?'), findsOneWidget);
        expect(find.text('Enviando'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('"Visto" debajo del último mensaje mío ya leído', (tester) async {
      await tester.pumpWidget(_app(ChatConversation(
        messages: [
          _m('1', false, 'Hola', DateTime(2026, 11, 28, 9)),
          _m('2', false, '¿Abren el lunes?', DateTime(2026, 11, 28, 9, 1)),
        ],
        thread: ChatThread(customerId: 'u', ownerReadAt: DateTime(2026, 11, 28, 9, 5)),
        asOwner: false,
        now: _now,
        empty: const SizedBox(),
      )));
      expect(find.text('Visto'), findsOneWidget);
    });

    testWidgets('sin mensajes: invitación y botones para empezar', (tester) async {
      String? picked;
      await tester.pumpWidget(_app(ChatConversation(
        messages: const [],
        thread: null,
        asOwner: false,
        now: _now,
        empty: ChatEmpty.customer(name: 'Alfonso Núñez', onPick: (s) => picked = s),
      )));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Escríbele a Alfonso'), findsOneWidget);
      await tester.tap(find.text(chatStarters.first));
      expect(picked, chatStarters.first);
    });

    testWidgets('mantener presionado copia el mensaje', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      await tester.pumpWidget(_app(ChatConversation(
        messages: [_m('1', true, 'CLABE 1234', DateTime(2026, 11, 28, 9))],
        thread: null,
        asOwner: true,
        now: _now,
        empty: const SizedBox(),
      )));
      await tester.longPress(find.text('CLABE 1234'));
      await tester.pump();
      expect(copied, 'CLABE 1234');
      expect(find.text('Mensaje copiado'), findsOneWidget);
    });

    testWidgets('la caja de texto solo deja mandar si hay algo escrito', (tester) async {
      final c = TextEditingController();
      var sent = 0;
      await tester.pumpWidget(_app(Column(
        children: [
          const Spacer(),
          ChatComposer(controller: c, onSend: () => sent++, quickReplies: ownerQuickReplies),
        ],
      )));
      await tester.tap(find.byIcon(Icons.send_rounded));
      expect(sent, 0);
      // Respuesta rápida: llena la caja (no la manda).
      await tester.tap(find.text(ownerQuickReplies.first));
      await tester.pump();
      expect(c.text, ownerQuickReplies.first);
      expect(sent, 0);
      await tester.tap(find.byIcon(Icons.send_rounded));
      expect(sent, 1);
    });

    for (final width in [320.0, 412.0, 900.0]) {
      testWidgets('bandeja del dueño sin errores a ${width.toInt()} de ancho', (tester) async {
        ChatThread? opened;
        await tester.pumpWidget(_app(
          ChatInboxView(
            threads: [
              ChatThread(
                customerId: 'a',
                customerName: 'Ana López Hernández de la Garza',
                lastText: '¿Me apartas 6 chocolatines para el lunes en la mañana, porfa?',
                lastAt: DateTime(2026, 11, 28, 21, 10),
                unreadOwner: 12,
              ),
              ChatThread(
                customerId: 'b',
                customerName: 'Beto',
                lastText: 'Gracias',
                lastFromOwner: true,
                lastAt: DateTime(2026, 11, 25, 10),
              ),
            ],
            now: _now,
            onOpen: (t) => opened = t,
          ),
          width: width,
        ));
        expect(find.text('1 cliente te escribió'), findsOneWidget);
        expect(find.text('12'), findsOneWidget);
        expect(find.text('Tú: Gracias'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Beto'));
        expect(opened?.customerId, 'b');
      });
    }

    testWidgets('bandeja vacía', (tester) async {
      await tester.pumpWidget(_app(ChatInboxView(threads: const [], now: _now, onOpen: (_) {})));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Todavía no te escriben'), findsOneWidget);
    });

    testWidgets('botón "Chat" de arriba con su numerito', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_app(Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [ChatButtonView(unread: 2, onTap: () => taps++)],
      )));
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.text('Chat'));
      expect(taps, 1);
    });

    for (final width in [320.0, 360.0, 700.0, 960.0]) {
      testWidgets('contacto con "Mandar mensaje" a ${width.toInt()} de ancho', (tester) async {
        var taps = 0;
        await tester.pumpWidget(_app(
          // Como en el menú: dentro de una lista que se desliza.
          SingleChildScrollView(
            child: ContactCardView(name: 'Alfonso Núñez', phone: '8129332077', onChat: () => taps++),
          ),
          width: width,
          height: 400,
        ));
        expect(find.text('Mandar mensaje'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);
        expect(find.text('Llamar'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Mandar mensaje'));
        expect(taps, 1);
      });
    }
  });
}
