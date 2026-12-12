import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../logic/account.dart';
import '../../logic/chat.dart';
import '../../models.dart';
import '../../services/push.dart';
import '../../services/repo.dart';
import '../customer/contact_card.dart' show contactNameOf, contactPhoneOf, initialsOf;
import '../customer/my_orders_page.dart' show whatsAppUrl;
import '../format.dart';
import '../owner/block_customer.dart';
import '../push_reminder.dart';
import '../theme.dart';
import '../widgets.dart';

/// El cliente abre su chat con el dueño. [draft]: texto que ya sale escrito
/// (por ejemplo "Te escribo por mi pedido del…").
Future<void> openCustomerChat(BuildContext context, String uid, {String draft = ''}) {
  if (Push.openChat == uid) return Future.value();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ChatPage(customerId: uid, asOwner: false, draft: draft)),
  );
}

/// El dueño abre la conversación con un cliente.
Future<void> openOwnerChat(BuildContext context, String customerId, {String name = '', String phone = ''}) {
  if (Push.openChat == customerId) return Future.value();
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChatPage(customerId: customerId, asOwner: true, customerName: name, phone: phone),
    ),
  );
}

/// Chat directo entre un cliente y el dueño. Es la misma pantalla para los dos:
/// [asOwner] dice de qué lado se ve. Todo queda guardado (no se borra nada).
class ChatPage extends StatefulWidget {
  /// La conversación es la de este cliente (su uid).
  final String customerId;
  final bool asOwner;

  /// Para el encabezado del dueño mientras carga.
  final String customerName;
  final String phone;
  final String draft;

  const ChatPage({
    super.key,
    required this.customerId,
    required this.asOwner,
    this.customerName = '',
    this.phone = '',
    this.draft = '',
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final _thread = Repo.instance.chat(widget.customerId).asBroadcastStream();
  late final _messages = Repo.instance.chatMessages(widget.customerId);
  late final _config = Repo.instance.config();

  /// Para el dueño: los datos del cliente (si está bloqueado).
  late final Stream<AppUser?> _customer =
      widget.asOwner ? Repo.instance.userStream(widget.customerId) : const Stream.empty();
  late final _text = TextEditingController(text: widget.draft);
  late final _lifecycle = AppLifecycleListener(onResume: () => _markRead(_last));

  ChatThread? _last;
  bool _marking = false;
  String? _previousOpen;

  @override
  void initState() {
    super.initState();
    _previousOpen = Push.openChat;
    Push.openChat = widget.customerId;
    _lifecycle;
  }

  @override
  void dispose() {
    if (Push.openChat == widget.customerId) Push.openChat = _previousOpen;
    _lifecycle.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Si hay mensajes del otro sin leer y la app está en pantalla, se marcan leídos.
  void _markRead(ChatThread? t) {
    _last = t;
    if (t == null || _marking || unreadFor(t, asOwner: widget.asOwner) == 0) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _marking = true;
    Repo.instance
        .markChatRead(widget.customerId, asOwner: widget.asOwner)
        .catchError((Object _) {})
        .whenComplete(() => _marking = false);
  }

  void _send() {
    final text = cleanChatText(_text.text);
    if (text == null) return;
    // Ya mandó sus 10 seguidos: el servidor no lo dejaría (ver firestore.rules).
    if (!widget.asOwner && chatLimitReached(_last)) return;
    _text.clear();
    HapticFeedback.selectionClick();
    final messenger = ScaffoldMessenger.of(context);
    // Sin esperar: el mensaje sale luego luego y se sube solo en cuanto hay señal.
    unawaited(
      Repo.instance
          .sendChatMessage(widget.customerId, text, fromOwner: widget.asOwner)
          .catchError((Object e) {
        if (mounted && _text.text.trim().isEmpty) _text.text = text;
        messenger.showSnackBar(
          const SnackBar(content: Text('No se pudo mandar el mensaje. Inténtalo otra vez en un momento.')),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<ChatThread?>(
      stream: _thread,
      builder: (context, threadSnap) {
        final thread = threadSnap.data;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _markRead(thread);
        });
        return StreamBuilder<AppConfig>(
          stream: _config,
          builder: (context, cfgSnap) {
            final contact = contactNameOf(cfgSnap.data);
            final name = widget.asOwner
                ? (thread?.customerName.isNotEmpty == true ? thread!.customerName : widget.customerName)
                : contact;
            final phone =
                widget.asOwner ? (thread?.phone.isNotEmpty == true ? thread!.phone : widget.phone) : '';
            return StreamBuilder<AppUser?>(
              stream: _customer,
              builder: (context, userSnap) {
                final blocked = widget.asOwner && (userSnap.data?.blocked ?? thread?.blocked ?? false);
                final limit = !widget.asOwner && chatLimitReached(thread);
                final hint = widget.asOwner ? null : chatLeftHint(thread);
                return Scaffold(
                  appBar: AppBar(
                    toolbarHeight: 64,
                    titleSpacing: 0,
                    title: ChatHeader(
                      name: name.isEmpty ? 'Cliente' : name,
                      subtitle: widget.asOwner
                          ? (phone.isEmpty ? 'Cliente' : prettyPhone(phone))
                          : 'Panaderoso · te contesta aquí mismo',
                    ),
                    actions: [
                      if (widget.asOwner && phone.isNotEmpty) ...[
                        IconButton(
                          tooltip: 'WhatsApp',
                          icon: const Icon(Icons.chat_rounded),
                          onPressed: () =>
                              launchUrl(whatsAppUrl(phone, ''), mode: LaunchMode.externalApplication)
                                  .catchError((_) => false),
                        ),
                        IconButton(
                          tooltip: 'Llamar',
                          icon: const Icon(Icons.call_rounded),
                          onPressed: () =>
                              launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'\D'), '')))
                                  .catchError((_) => false),
                        ),
                      ],
                      if (widget.asOwner)
                        PopupMenuButton<String>(
                          tooltip: 'Más opciones',
                          onSelected: (_) => confirmBlockCustomer(
                            context,
                            uid: widget.customerId,
                            name: name,
                            block: !blocked,
                          ),
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'bloquear',
                              child: ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(blocked ? Icons.lock_open_rounded : Icons.block_rounded,
                                    color: blocked ? Pan.salvia : Pan.terracota),
                                title: Text(blocked ? 'Desbloquear' : 'Bloquear a este cliente'),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(width: 4),
                    ],
                  ),
                  body: Column(
                    children: [
                      if (blocked)
                        ChatBlockedBanner(
                          name: name,
                          onUnblock: () => confirmBlockCustomer(
                            context,
                            uid: widget.customerId,
                            name: name,
                            block: false,
                          ),
                        ),
                      if (!widget.asOwner && !kIsWeb)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(12, 4, 12, 0),
                          child: PushReminder(
                            compact: true,
                            compactText: 'Préndelos y te avisamos en cuanto te contesten.',
                          ),
                        ),
                      Expanded(
                        child: StreamBuilder<List<ChatMessage>>(
                          stream: _messages,
                          builder: (context, snap) {
                            if (snap.hasError) {
                              return const EmptyState(
                                title: 'No se pudo abrir el chat',
                                message: 'Revisa tu internet y vuelve a entrar.',
                              );
                            }
                            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                            return ChatConversation(
                              messages: snap.data!,
                              thread: thread,
                              asOwner: widget.asOwner,
                              now: DateTime.now(),
                              empty: widget.asOwner
                                  ? ChatEmpty.owner(name: name)
                                  : ChatEmpty.customer(
                                      name: contact,
                                      onPick: (s) {
                                        _text.text = s;
                                        _text.selection = TextSelection.collapsed(offset: s.length);
                                      },
                                    ),
                            );
                          },
                        ),
                      ),
                      if (limit)
                        ChatLimitNotice(phone: contactPhoneOf(cfgSnap.data))
                      else ...[
                        if (hint != null) ChatLeftHint(hint),
                        ChatComposer(
                          controller: _text,
                          onSend: _send,
                          quickReplies: widget.asOwner ? ownerQuickReplies : const [],
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// Para el dueño, arriba del chat de un cliente que bloqueó.
class ChatBlockedBanner extends StatelessWidget {
  final String name;
  final VoidCallback onUnblock;
  const ChatBlockedBanner({super.key, required this.name, required this.onUnblock});

  @override
  Widget build(BuildContext context) {
    final who = name.trim().isEmpty ? 'este cliente' : name.trim().split(RegExp(r'\s+')).first;
    return Container(
      width: double.infinity,
      color: const Color(0xFFF8E1DC),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: [
          const Icon(Icons.block_rounded, color: Pan.terracota, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Bloqueaste a $who: ya no te puede escribir ni hacer pedidos.',
              style: const TextStyle(fontWeight: FontWeight.w700, color: Pan.terracota, height: 1.3),
            ),
          ),
          TextButton(onPressed: onUnblock, child: const Text('Desbloquear')),
        ],
      ),
    );
  }
}

/// Para el cliente, arriba de la caja de texto: cuántos mensajes le quedan.
class ChatLeftHint extends StatelessWidget {
  final String text;
  const ChatLeftHint(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: Pan.mielClara.withValues(alpha: 0.6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Pan.tostado),
        ),
      );
}

/// En lugar de la caja de texto cuando el cliente ya mandó sus [maxChatStreak]
/// mensajes seguidos sin respuesta.
class ChatLimitNotice extends StatelessWidget {
  /// Para "Llamar" si es urgente.
  final String phone;
  const ChatLimitNotice({super.key, required this.phone});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Pan.papel,
      child: Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Pan.harina))),
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                child: Row(
                  children: [
                    const Text('⏳', style: TextStyle(fontSize: 26)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Ya mandaste $maxChatStreak mensajes seguidos',
                              style: theme.textTheme.titleSmall!.copyWith(color: Pan.cacao)),
                          const SizedBox(height: 2),
                          Text(
                            'Cuando te contesten podrás escribir más. ¿Es urgente? Llámanos.',
                            style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.call_rounded, size: 20),
                      label: const Text('Llamar'),
                      onPressed: () =>
                          launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'\D'), '')))
                              .catchError((_) => false),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bolita con las iniciales (como en el contacto del menú).
class ChatAvatar extends StatelessWidget {
  final String name;
  final double size;

  /// Con miel (tiene mensajes nuevos) o apagada.
  final bool bright;
  const ChatAvatar({super.key, required this.name, this.size = 42, this.bright = true});

  @override
  Widget build(BuildContext context) {
    final initials = initialsOf(name);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: bright ? Pan.gradienteMiel : null,
        color: bright ? null : Pan.harina,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? '🐻' : initials,
        style: TextStyle(
          fontFamily: 'Fraunces',
          fontWeight: FontWeight.w700,
          fontSize: size * 0.38,
          color: Pan.cacao,
          height: 1,
        ),
      ),
    );
  }
}

/// Encabezado del chat: bolita, nombre y una línea abajo.
class ChatHeader extends StatelessWidget {
  final String name;
  final String subtitle;
  const ChatHeader({super.key, required this.name, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        ChatAvatar(name: name, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium!.copyWith(fontSize: 17)),
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela)),
            ],
          ),
        ),
      ],
    );
  }
}

/// La conversación: burbujas con separadores de día. La más nueva queda abajo
/// y la lista empieza abajo (como en WhatsApp).
class ChatConversation extends StatelessWidget {
  final List<ChatMessage> messages;
  final ChatThread? thread;
  final bool asOwner;
  final DateTime now;

  /// Lo que se ve si todavía no hay mensajes.
  final Widget empty;
  const ChatConversation({
    super.key,
    required this.messages,
    required this.thread,
    required this.asOwner,
    required this.now,
    required this.empty,
  });

  @override
  Widget build(BuildContext context) {
    if (messages.isEmpty) return empty;
    final rows = chatRows(messages, now);
    // El último mensaje mío ya subido: debajo lleva "Visto" si el otro ya lo vio.
    ChatMessage? lastMine;
    for (final r in rows.reversed) {
      if (r is ChatMessageRow && r.message.fromOwner == asOwner) {
        lastMine = r.message;
        break;
      }
    }
    final seen = lastMine != null && seenByOther(lastMine, thread, asOwner: asOwner);
    final reversed = rows.reversed.toList();
    return LayoutBuilder(builder: (context, c) {
      final pad = ReadableList.pad(c.maxWidth, const EdgeInsets.fromLTRB(12, 12, 12, 12), maxWidth: 760);
      final bubbleMax = (c.maxWidth - pad.horizontal) * 0.8;
      return ListView.builder(
        reverse: true,
        padding: pad,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: reversed.length,
        itemBuilder: (context, i) => switch (reversed[i]) {
          ChatDayRow(:final label) => _DayChip(label),
          ChatMessageRow(:final message, :final first, :final last) => ChatBubble(
              key: ValueKey(message.id),
              message: message,
              mine: message.fromOwner == asOwner,
              first: first,
              last: last,
              maxWidth: bubbleMax,
              read: message.fromOwner == asOwner && seenByOther(message, thread, asOwner: asOwner),
              seen: seen && identical(message, lastMine),
            ),
        },
      );
    });
  }
}

class _DayChip extends StatelessWidget {
  final String label;
  const _DayChip(this.label);

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(12)),
          child: Text(label,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Pan.canela)),
        ),
      );
}

/// Una burbuja. Las mías van a la derecha y de miel; las del otro a la izquierda, blancas.
class ChatBubble extends StatelessWidget {
  final ChatMessage message;
  final bool mine;
  final bool first;
  final bool last;
  final double maxWidth;

  /// Ya lo leyó el otro: palomitas azules.
  final bool read;

  /// Debajo dice "Visto" (solo el último mensaje mío, si ya lo vio el otro).
  final bool seen;
  const ChatBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.first,
    required this.last,
    required this.maxWidth,
    this.read = false,
    this.seen = false,
  });

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: message.text));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mensaje copiado')));
    }
  }

  @override
  Widget build(BuildContext context) {
    const big = Radius.circular(20);
    const small = Radius.circular(6);
    // Las burbujas seguidas del mismo lado se "pegan" por ese lado.
    final radius = BorderRadius.only(
      topLeft: !mine && !first ? small : big,
      topRight: mine && !first ? small : big,
      bottomLeft: !mine ? small : big,
      bottomRight: mine ? small : big,
    );
    final at = message.at;
    final time = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          at == null ? 'Enviando' : chatClock(at),
          style: TextStyle(fontSize: 11, color: mine ? const Color(0xFF7A5216) : Pan.canela),
        ),
        if (mine) ...[
          const SizedBox(width: 4),
          Icon(
            message.pending
                ? Icons.schedule_rounded
                : (read || seen ? Icons.done_all_rounded : Icons.check_rounded),
            size: 14,
            color: read || seen ? Pan.cielo : const Color(0xFF7A5216),
          ),
        ],
      ],
    );
    final bubble = GestureDetector(
      onLongPress: () => _copy(context),
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth.clamp(180, 560)),
        padding: const EdgeInsets.fromLTRB(14, 9, 12, 7),
        decoration: BoxDecoration(
          gradient: mine ? Pan.gradienteMiel : null,
          color: mine ? null : Pan.papel,
          borderRadius: radius,
          boxShadow: const [BoxShadow(color: Color(0x143B2A1E), blurRadius: 6, offset: Offset(0, 2))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: Text(
                message.text,
                style: const TextStyle(fontSize: 15.5, height: 1.3, color: Pan.cacao),
              ),
            ),
            const SizedBox(height: 2),
            time,
          ],
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(top: first ? 6 : 2),
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Opacity(opacity: message.pending ? 0.75 : 1, child: bubble),
          if (seen)
            const Padding(
              padding: EdgeInsets.only(top: 3, right: 4),
              child: Text('Visto',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Pan.cielo)),
            ),
        ],
      ),
    );
  }
}

/// Lo que se ve antes del primer mensaje.
class ChatEmpty extends StatelessWidget {
  final String title;
  final String message;
  final List<String> starters;
  final ValueChanged<String>? onPick;
  const ChatEmpty(
      {super.key, required this.title, required this.message, this.starters = const [], this.onPick});

  factory ChatEmpty.customer({required String name, required ValueChanged<String> onPick}) {
    final first = name.trim().split(RegExp(r'\s+')).first;
    return ChatEmpty(
      title: 'Escríbele a ${first.isEmpty ? 'Panaderoso' : first}',
      message: 'Pedidos especiales, dudas o lo que se te antoje. Te contesta aquí mismo '
          'y te llega un aviso. Todo lo que platiquen se queda guardado aquí.',
      starters: chatStarters,
      onPick: onPick,
    );
  }

  factory ChatEmpty.owner({required String name}) => ChatEmpty(
        title: 'Todavía no hay mensajes',
        message: 'Escríbele a ${name.isEmpty ? 'este cliente' : name}: le llega un aviso en su celular '
            'y te puede contestar aquí.',
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: FadeSlideIn(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FloatingBear(size: 96),
                const SizedBox(height: 16),
                Text(title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium!.copyWith(color: Pan.canela)),
                if (starters.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in starters)
                        ActionChip(
                          label: Text(s),
                          backgroundColor: Pan.papel,
                          side: const BorderSide(color: Pan.mielClara),
                          onPressed: () => onPick?.call(s),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Caja para escribir y botón de mandar. [quickReplies]: botoncitos que llenan la caja
/// (solo se ven mientras está vacía).
class ChatComposer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSend;
  final List<String> quickReplies;
  const ChatComposer(
      {super.key, required this.controller, required this.onSend, this.quickReplies = const []});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Pan.papel,
      elevation: 0,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Pan.harina)),
        ),
        child: SafeArea(
          top: false,
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final canSend = value.text.trim().isNotEmpty;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (quickReplies.isNotEmpty && !canSend)
                    // En pantalla ancha, alineados con la caja de texto.
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 784),
                        child: SizedBox(
                          height: 46,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                            children: [
                              for (final q in quickReplies)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(q),
                                    backgroundColor: Pan.crema,
                                    side: const BorderSide(color: Pan.mielClara),
                                    onPressed: () {
                                      controller.text = q;
                                      controller.selection = TextSelection.collapsed(offset: q.length);
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: TextField(
                                controller: controller,
                                minLines: 1,
                                maxLines: 5,
                                textCapitalization: TextCapitalization.sentences,
                                keyboardType: TextInputType.multiline,
                                inputFormatters: [LengthLimitingTextInputFormatter(maxChatLength)],
                                decoration: InputDecoration(
                                  hintText: 'Escribe un mensaje…',
                                  filled: true,
                                  fillColor: Pan.crema,
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(24),
                                    borderSide: BorderSide.none,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(24),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(24),
                                    borderSide: const BorderSide(color: Pan.miel, width: 1.5),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Tooltip(
                              message: 'Mandar',
                              child: Pressable(
                                onTap: canSend ? onSend : null,
                                haptic: false,
                                scale: 0.9,
                                child: AnimatedContainer(
                                  duration: Motion.of(context, Motion.rapido),
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: canSend ? Pan.gradienteCaramelo : null,
                                    color: canSend ? null : const Color(0xFFE6D9C4),
                                  ),
                                  child: Icon(
                                    Icons.send_rounded,
                                    size: 22,
                                    color: canSend ? Colors.white : const Color(0xFFA6927C),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
