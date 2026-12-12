import '../models.dart';

/// Protección contra trolls: confirmar el correo de las cuentas nuevas, bloquear
/// clientes y límite de mensajes seguidos en el chat. Lo que de verdad lo hace
/// cumplir está en el servidor (firestore.rules y functions/index.js); aquí solo
/// se decide qué enseñar en la app.

/// Desde cuándo las cuentas nuevas tienen que confirmar su correo antes de pedir o
/// escribir: medianoche del 12 de diciembre de 2026 en Monterrey. Las de antes no
/// (ya eran clientes). Igual que VERIFICAR_DESDE en functions/index.js.
final verifyEmailSince = DateTime.utc(2026, 12, 12, 6);

/// Cuántos mensajes seguidos puede mandar un cliente en el chat sin que le contesten
/// (igual que en firestore.rules → sumaUnMensaje).
const maxChatStreak = 10;

/// Desde cuántos mensajes restantes se le avisa al cliente cuántos le quedan.
const chatStreakWarnAt = 3;

/// ¿Tiene que confirmar su correo antes de usar la app? Solo los clientes con cuenta
/// nueva (creada desde [verifyEmailSince]) o que el servidor marcó, y que todavía no
/// lo confirman. El dueño y la caja del mercadito nunca.
bool needsEmailVerification({
  required Role role,
  required bool emailVerified,
  DateTime? createdAt,
  bool marked = false,
}) {
  if (role != Role.cliente || emailVerified) return false;
  if (marked) return true;
  return createdAt != null && !createdAt.toUtc().isBefore(verifyEmailSince);
}

/// Cuántos mensajes más puede mandar el cliente antes de que le contesten.
int chatMessagesLeft(ChatThread? t) {
  final left = maxChatStreak - (t?.customerStreak ?? 0);
  return left < 0 ? 0 : left;
}

/// Ya mandó [maxChatStreak] seguidos: tiene que esperar a que le contesten.
bool chatLimitReached(ChatThread? t) => chatMessagesLeft(t) == 0;

/// "Puedes mandar 2 mensajes más…" (null si todavía le quedan muchos o ya no le quedan).
String? chatLeftHint(ChatThread? t) {
  final left = chatMessagesLeft(t);
  if (left == 0 || left > chatStreakWarnAt) return null;
  return left == 1
      ? 'Puedes mandar 1 mensaje más. Luego, espera a que te contesten.'
      : 'Puedes mandar $left mensajes más. Luego, espera a que te contesten.';
}

/// Lo que pasa al bloquear (para el aviso antes de hacerlo).
String blockExplanation(String name) {
  final who = name.trim().isEmpty ? 'Este cliente' : name.trim();
  return '$who ya no podrá hacer pedidos, mandarte mensajes, opiniones ni ideas de pan, '
      'ni pedir días. Tampoco verá por dónde vas cuando repartes.\n\n'
      'Lo que ya pidió no se cambia: si tiene un pedido pendiente, cancélalo tú en Pedidos.\n\n'
      'Lo puedes desbloquear cuando quieras en Clientes → 🚫 Bloqueados.';
}

/// WhatsApp que manda el cliente si no le llega el correo para confirmar.
String verifyHelpText(String email) =>
    '¡Hola! No me llega el correo para confirmar mi cuenta de Panaderoso 🐻 (mi correo es $email).';

/// Cómo terminó "Mandar el correo otra vez".
enum VerifySend {
  /// Salió el correo de Panaderoso (o el de Firebase).
  sent,

  /// Ya se mandaron varios hace poco: que revise su correo.
  wait,

  /// Resulta que ya lo había confirmado.
  alreadyVerified,
}
