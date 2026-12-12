import 'package:intl/intl.dart';

import '../models.dart';

/// Lo más largo que puede ser un mensaje del chat (igual que en firestore.rules).
const maxChatLength = 1000;

/// Lo que se le ofrece al cliente para empezar a escribir (toca uno y se llena la caja).
const chatStarters = [
  '¿Tienen pan para hoy?',
  'Quiero hacer un pedido especial',
  'Tengo una duda con mi pedido',
  '¿Hacen pedidos para fiestas?',
];

/// Respuestas rápidas del dueño (se pueden cambiar antes de mandar).
const ownerQuickReplies = [
  '¡Claro que sí! 🐻',
  'Ahorita te confirmo',
  '¡Gracias por tu pedido!',
  'Ya va en camino 🚗',
];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Hora del mensaje en la burbuja: "9:24 p. m.".
String chatClock(DateTime d) => DateFormat('h:mm a', 'es_MX').format(d);

/// Hora en la bandeja: "9:24 p. m." si es de hoy, "Ayer", "sábado" (esta semana) o "28 nov".
String chatListTime(DateTime at, DateTime now) {
  final days = _day(now).difference(_day(at)).inDays;
  if (days <= 0) return chatClock(at);
  if (days == 1) return 'Ayer';
  if (days < 7) return DateFormat('EEEE', 'es_MX').format(at);
  if (at.year == now.year) return DateFormat('d MMM', 'es_MX').format(at).replaceAll('.', '');
  return DateFormat('d MMM yyyy', 'es_MX').format(at).replaceAll('.', '');
}

/// Separador de días en la conversación: "Hoy", "Ayer", "Jueves 26 de noviembre".
String chatDayHeader(DateTime d, DateTime now) {
  final days = _day(now).difference(_day(d)).inDays;
  if (days <= 0) return 'Hoy';
  if (days == 1) return 'Ayer';
  final f = d.year == now.year ? "EEEE d 'de' MMMM" : "d 'de' MMMM 'de' yyyy";
  final s = DateFormat(f, 'es_MX').format(d);
  return s[0].toUpperCase() + s.substring(1);
}

/// Un renglón de la conversación: o un separador de día, o un mensaje.
/// [first]/[last]: si es el primero/último de una tanda seguida del mismo lado
/// (para juntar las burbujas y poner la hora solo en la última).
sealed class ChatRow {
  const ChatRow();
}

class ChatDayRow extends ChatRow {
  final String label;
  const ChatDayRow(this.label);
}

class ChatMessageRow extends ChatRow {
  final ChatMessage message;
  final bool first;
  final bool last;
  const ChatMessageRow(this.message, {required this.first, required this.last});
}

/// Los mensajes no subidos todavía (sin hora del servidor) van al final, como "ahorita".
DateTime chatTimeOf(ChatMessage m, DateTime now) => m.at ?? now;

/// Arma la conversación en orden, con separadores de día. [messages] puede venir en cualquier orden.
List<ChatRow> chatRows(List<ChatMessage> messages, DateTime now) {
  final list = [...messages]..sort((a, b) => chatTimeOf(a, now).compareTo(chatTimeOf(b, now)));
  final rows = <ChatRow>[];
  DateTime? lastDay;
  for (var i = 0; i < list.length; i++) {
    final m = list[i];
    final t = chatTimeOf(m, now);
    final day = _day(t);
    final newDay = lastDay == null || day != lastDay;
    if (newDay) rows.add(ChatDayRow(chatDayHeader(t, now)));
    lastDay = day;
    final prev = i > 0 ? list[i - 1] : null;
    final next = i + 1 < list.length ? list[i + 1] : null;
    final first = newDay || prev == null || prev.fromOwner != m.fromOwner;
    final last = next == null ||
        next.fromOwner != m.fromOwner ||
        _day(chatTimeOf(next, now)) != day ||
        chatTimeOf(next, now).difference(t).inMinutes >= 5;
    rows.add(ChatMessageRow(m, first: first, last: last));
  }
  return rows;
}

/// Lo que se ve en la bandeja debajo del nombre: "Tú: Ahorita te confirmo".
String chatPreview(ChatThread t, {required bool forOwner}) {
  final text = t.lastText.replaceAll(RegExp(r'\s+'), ' ').trim();
  final mine = forOwner ? t.lastFromOwner : !t.lastFromOwner;
  return mine ? 'Tú: $text' : text;
}

/// Mensajes sin leer de este lado.
int unreadFor(ChatThread? t, {required bool asOwner}) {
  if (t == null) return 0;
  return asOwner ? t.unreadOwner : t.unreadCustomer;
}

/// Cuántas conversaciones tienen mensajes que el dueño no ha leído (el numerito del panel).
int chatsWithUnread(Iterable<ChatThread> threads) => threads.where((t) => t.unreadOwner > 0).length;

/// Bandeja del dueño: la conversación más reciente primero.
List<ChatThread> sortedChats(Iterable<ChatThread> threads) {
  final list = threads.where((t) => t.lastAt != null || t.lastText.isNotEmpty).toList()
    ..sort((a, b) => (b.lastAt ?? DateTime(2100)).compareTo(a.lastAt ?? DateTime(2100)));
  return list;
}

/// ¿El otro ya vio este mensaje mío? (para el "Visto" debajo del último).
bool seenByOther(ChatMessage m, ChatThread? t, {required bool asOwner}) {
  final at = m.at;
  if (t == null || at == null || m.pending) return false;
  final read = asOwner ? t.customerReadAt : t.ownerReadAt;
  return read != null && !read.isBefore(at);
}

/// Lo más largo del pedacito del mensaje original que va en la cita (igual que en firestore.rules).
const maxReplySnippet = 200;

/// La cita para contestar [m]: su id, de quién es y su texto en una sola línea (cortado).
ChatReply replyTo(ChatMessage m) {
  final t = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return ChatReply(
    id: m.id,
    fromOwner: m.fromOwner,
    text: t.length > maxReplySnippet ? '${_cut(t, maxReplySnippet - 1)}…' : t,
  );
}

/// Corta [s] a [n] letras sin partir un emoji a la mitad.
String _cut(String s, int n) {
  var end = n;
  final last = s.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return s.substring(0, end).trimRight();
}

/// Quién escribió el mensaje citado, como se ve arriba de la cita: "Tú" si fue de
/// este lado; si no, el nombre del otro ([otherName]) o "Cliente"/"Panaderoso".
String replyAuthor(ChatReply r, {required bool asOwner, String otherName = ''}) {
  if (r.fromOwner == asOwner) return 'Tú';
  final name = otherName.trim();
  if (name.isNotEmpty) return name;
  return asOwner ? 'Cliente' : 'Panaderoso';
}

/// El texto que de verdad se manda: sin espacios de más al principio y al final.
/// Null si no hay nada que mandar.
String? cleanChatText(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  return t.length > maxChatLength ? t.substring(0, maxChatLength) : t;
}

/// Buscar en la bandeja por nombre o teléfono (sin acentos ni mayúsculas).
bool chatMatches(ChatThread t, String query) {
  final q = _plain(query);
  if (q.isEmpty) return true;
  return _plain(t.customerName).contains(q) || t.phone.replaceAll(RegExp(r'\D'), '').contains(q);
}

String _plain(String s) {
  const from = 'áéíóúüñÁÉÍÓÚÜÑ';
  const to = 'aeiouunAEIOUUN';
  final b = StringBuffer();
  for (final ch in s.trim().toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().toLowerCase();
}
