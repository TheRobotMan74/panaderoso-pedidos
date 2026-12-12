import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/chat.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/chat/chat_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

final _now = DateTime(2026, 12, 11, 21, 30);

ChatMessage _m(String id, bool owner, String text, DateTime? at, {ChatReply? reply}) =>
    ChatMessage(id: id, fromOwner: owner, text: text, at: at, replyTo: reply);

Widget _app(Widget child, {double width = 360, double height = 700}) => MaterialApp(
      theme: buildPanTheme(),
      home: Scaffold(
        body: Center(child: SizedBox(width: width, height: height, child: child)),
      ),
    );

void main() {
  setUpAll(() => initializeDateFormatting('es_MX'));

  group('Responder: datos', () {
    test('la cita lleva el id, de quién es y el texto en una línea', () {
      final r = replyTo(_m('a1', true, '  ¿Cuántos\n  te aparto?  ', _now));
      expect(r.id, 'a1');
      expect(r.fromOwner, isTrue);
      expect(r.text, '¿Cuántos te aparto?');
      expect(r.toMap(), {'id': 'a1', 'from': 'dueno', 'text': '¿Cuántos te aparto?'});
    });

    test('mensajes largos se cortan a 200 letras sin partir un emoji', () {
      final largo = replyTo(_m('a', false, 'pan ' * 100, _now));
      expect(largo.text.length, lessThanOrEqualTo(maxReplySnippet));
      expect(largo.text.endsWith('…'), isTrue);
      // 'x' + 🥐 × 120: el corte cae a la mitad de un emoji y se recorre uno.
      final emojis = replyTo(_m('b', false, 'x${'🥐' * 120}', _now));
      expect(emojis.text.length, lessThanOrEqualTo(maxReplySnippet));
      expect(emojis.text.runes.where((r) => r >= 0xD800 && r <= 0xDFFF), isEmpty);
      expect(emojis.text, startsWith('x🥐🥐'));
    });

    test('se lee del mensaje guardado y los mensajes viejos no traen cita', () {
      final m = ChatMessage.fromMap('n', {
        'from': 'cliente',
        'text': 'Sí, 6 por favor',
        'replyTo': {'id': 'a1', 'from': 'dueno', 'text': '¿Cuántos te aparto?'},
      });
      expect(m.replyTo!.id, 'a1');
      expect(m.replyTo!.fromOwner, isTrue);
      expect(m.replyTo!.text, '¿Cuántos te aparto?');
      expect(ChatMessage.fromMap('v', {'from': 'cliente', 'text': 'Hola'}).replyTo, isNull);
      expect(
          ChatMessage.fromMap('x', {'from': 'cliente', 'text': 'Hola', 'replyTo': 'raro'}).replyTo, isNull);
    });

    test('quién escribió el mensaje citado', () {
      const delDueno = ChatReply(id: 'a', fromOwner: true, text: 'x');
      const delCliente = ChatReply(id: 'b', fromOwner: false, text: 'x');
      expect(replyAuthor(delDueno, asOwner: true, otherName: 'Ana'), 'Tú');
      expect(replyAuthor(delCliente, asOwner: true, otherName: 'Ana López'), 'Ana López');
      expect(replyAuthor(delCliente, asOwner: true), 'Cliente');
      expect(replyAuthor(delDueno, asOwner: false, otherName: 'Alfonso Núñez'), 'Alfonso Núñez');
      expect(replyAuthor(delDueno, asOwner: false), 'Panaderoso');
      expect(replyAuthor(delCliente, asOwner: false), 'Tú');
    });
  });

  group('Responder: pantallas', () {
    final conversacion = [
      _m('1', false, '¿Tienen chocolatines para mañana?', DateTime(2026, 12, 11, 9)),
      _m('2', true, '¡Claro que sí! 🐻 ¿Cuántos te aparto?', DateTime(2026, 12, 11, 9, 3)),
      _m('3', false, 'Seis por favor', DateTime(2026, 12, 11, 9, 4),
          reply: const ChatReply(id: '2', fromOwner: true, text: '¡Claro que sí! 🐻 ¿Cuántos te aparto?')),
      _m('4', true, 'Listo 👍', DateTime(2026, 12, 11, 9, 5),
          reply: ChatReply(id: '3', fromOwner: false, text: 'Seis por favor ' * 12)),
    ];

    for (final width in [320.0, 412.0, 900.0]) {
      testWidgets('burbujas con cita sin errores a ${width.toInt()} de ancho', (tester) async {
        await tester.pumpWidget(_app(
          ChatConversation(
            messages: conversacion,
            thread: null,
            asOwner: false,
            now: _now,
            otherName: 'Alfonso Núñez',
            onReply: (_) {},
            empty: const SizedBox(),
          ),
          width: width,
        ));
        expect(find.byType(ChatQuote), findsNWidgets(2));
        // Del lado del cliente: la cita del dueño lleva su nombre; la suya, "Tú".
        expect(find.text('Alfonso Núñez'), findsOneWidget);
        expect(find.text('Tú'), findsOneWidget);
        // Las mías siguen a la derecha y las del otro a la izquierda.
        expect(tester.getCenter(find.text('Seis por favor')).dx,
            greaterThan(tester.getCenter(find.text('Listo 👍')).dx));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('mantener presionado → Responder o Copiar', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      ChatMessage? replied;
      await tester.pumpWidget(_app(ChatConversation(
        messages: [_m('1', false, 'CLABE 1234', DateTime(2026, 12, 11, 9))],
        thread: null,
        asOwner: true,
        now: _now,
        onReply: (m) => replied = m,
        empty: const SizedBox(),
      )));
      await tester.longPress(find.text('CLABE 1234'));
      await tester.pumpAndSettle();
      expect(find.text('Responder'), findsOneWidget);
      await tester.tap(find.text('Responder'));
      await tester.pumpAndSettle();
      expect(replied?.id, '1');

      await tester.longPress(find.text('CLABE 1234'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar'));
      await tester.pumpAndSettle();
      expect(copied, 'CLABE 1234');
    });

    testWidgets('deslizar a la derecha contesta; poquito no', (tester) async {
      final replied = <String>[];
      await tester.pumpWidget(_app(ChatConversation(
        messages: [
          _m('1', false, 'Hola', DateTime(2026, 12, 11, 9)),
          _m('2', true, 'Qué tal', DateTime(2026, 12, 11, 9, 1))
        ],
        thread: null,
        asOwner: true,
        now: _now,
        onReply: (m) => replied.add(m.id),
        empty: const SizedBox(),
      )));
      await tester.drag(find.text('Hola'), const Offset(25, 0));
      await tester.pumpAndSettle();
      expect(replied, isEmpty);
      await tester.drag(find.text('Hola'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(replied, ['1']);
      // También los míos (como en WhatsApp).
      await tester.drag(find.text('Qué tal'), const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(replied, ['1', '2']);
      // Hacia la izquierda no hace nada.
      await tester.drag(find.text('Hola'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(replied, ['1', '2']);
    });

    testWidgets('en la compu: al pasar el mouse sale el botón Responder', (tester) async {
      final replied = <String>[];
      await tester.pumpWidget(_app(
        ChatConversation(
          messages: [
            _m('1', false, 'Hola', DateTime(2026, 12, 11, 9)),
            _m('2', true, 'Qué tal', DateTime(2026, 12, 11, 9, 1)),
          ],
          thread: null,
          asOwner: true,
          now: _now,
          onReply: (m) => replied.add(m.id),
          empty: const SizedBox(),
        ),
        width: 900,
      ));
      expect(find.byTooltip('Responder'), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('Hola')));
      await tester.pump();
      expect(find.byTooltip('Responder'), findsOneWidget);
      // Sale a la derecha de su burbuja (es del otro).
      expect(tester.getCenter(find.byTooltip('Responder')).dx,
          greaterThan(tester.getCenter(find.text('Hola')).dx));
      await tester.tap(find.byTooltip('Responder'));
      expect(replied, ['1']);
      await mouse.moveTo(tester.getCenter(find.text('Qué tal')));
      await tester.pump();
      // Del mío sale a la izquierda.
      expect(tester.getCenter(find.byTooltip('Responder')).dx,
          lessThan(tester.getCenter(find.text('Qué tal')).dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('tocar la cita sube hasta el mensaje original aunque esté muy arriba', (tester) async {
      final msgs = [
        _m('orig', true, 'Mañana abrimos a las 8', DateTime(2026, 12, 10, 9)),
        for (var i = 0; i < 60; i++) _m('m$i', i.isEven, 'Mensaje $i', DateTime(2026, 12, 11, 8, i)),
        _m('resp', false, '¿A las 8 en punto?', DateTime(2026, 12, 11, 10),
            reply: const ChatReply(id: 'orig', fromOwner: true, text: 'Mañana abrimos a las 8')),
      ];
      await tester.pumpWidget(_app(ChatConversation(
        messages: msgs,
        thread: null,
        asOwner: false,
        now: _now,
        otherName: 'Alfonso',
        onReply: (_) {},
        empty: const SizedBox(),
      )));
      final original = find.text('Mañana abrimos a las 8');
      // Al principio solo se ve la cita (el original está muy arriba).
      expect(original, findsOneWidget);
      await tester.tap(find.byType(ChatQuote));
      await tester.pumpAndSettle();
      // Ya se ve la burbuja del original, a media pantalla.
      final bubble = find.byWidgetPredicate((w) => w is ChatBubble && w.message.id == 'orig');
      expect(bubble, findsOneWidget);
      final y = tester.getCenter(bubble).dy;
      expect(y, inInclusiveRange(100, 500));
      expect((tester.widget(bubble) as ChatBubble).highlight, isTrue);
      expect(tester.takeException(), isNull);
      // Se ilumina un ratito y luego se apaga.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });

    testWidgets('cita de un mensaje que ya no está cargado: avisa', (tester) async {
      await tester.pumpWidget(_app(ChatConversation(
        messages: [
          _m('r', false, 'Sí', DateTime(2026, 12, 11, 9),
              reply: const ChatReply(id: 'viejo', fromOwner: true, text: 'Algo de hace meses')),
        ],
        thread: null,
        asOwner: false,
        now: _now,
        onReply: (_) {},
        empty: const SizedBox(),
      )));
      await tester.tap(find.byType(ChatQuote));
      await tester.pump();
      expect(find.text('Ese mensaje ya es muy viejo y no se ve aquí.'), findsOneWidget);
    });

    testWidgets('arriba de la caja: "Respondiendo a …" con ✕', (tester) async {
      var cancelled = 0;
      final c = TextEditingController();
      await tester.pumpWidget(_app(Column(
        children: [
          const Spacer(),
          ChatComposer(
            controller: c,
            onSend: () {},
            replyTo: const ChatReply(id: 'a', fromOwner: false, text: '¿Tienen pan para hoy?'),
            replyAuthor: 'Ana López',
            onCancelReply: () => cancelled++,
            quickReplies: ownerQuickReplies,
          ),
        ],
      )));
      expect(find.text('Respondiendo a Ana López'), findsOneWidget);
      expect(find.text('¿Tienen pan para hoy?'), findsOneWidget);
      await tester.tap(find.byTooltip('No contestar'));
      expect(cancelled, 1);
      await tester.pumpWidget(_app(Column(
        children: [
          const Spacer(),
          ChatComposer(
            controller: c,
            onSend: () {},
            replyTo: const ChatReply(id: 'a', fromOwner: true, text: 'Ya va en camino'),
            replyAuthor: 'Tú',
            onCancelReply: () {},
          ),
        ],
      )));
      expect(find.text('Respondiendo a tu mensaje'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
