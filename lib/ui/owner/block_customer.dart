import 'package:material_ui/material_ui.dart';

import '../../logic/account.dart';
import '../../services/repo.dart';
import '../theme.dart';

/// Bloquear o desbloquear a un cliente y confirmar su correo a mano. Lo usan el chat
/// y la sección Clientes. Lo hace el servidor (functions/index.js → bloquearCliente
/// y confirmarCorreoCliente).

String _who(String name) => name.trim().isEmpty ? 'este cliente' : name.trim();

/// Pregunta y bloquea (o desbloquea, con [block] false). Regresa true si se hizo.
Future<bool> confirmBlockCustomer(
  BuildContext context, {
  required String uid,
  required String name,
  required bool block,
}) async {
  final who = _who(name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(block ? Icons.block_rounded : Icons.lock_open_rounded,
          color: block ? Pan.terracota : Pan.salvia),
      title: Text(block ? '¿Bloquear a $who?' : '¿Desbloquear a $who?'),
      content: Text(block
          ? blockExplanation(name)
          : 'Vuelve a poder hacer pedidos, mandarte mensajes y todo lo demás en la app.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: block ? FilledButton.styleFrom(backgroundColor: Pan.terracota) : null,
          child: Text(block ? 'Bloquear' : 'Desbloquear'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Repo.instance.setCustomerBlocked(uid, block);
    messenger.showSnackBar(
        SnackBar(content: Text(block ? '🚫 Bloqueaste a $who' : 'Listo, desbloqueaste a $who')));
    return true;
  } on RejectedByServer catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (_) {
    messenger
        .showSnackBar(const SnackBar(content: Text('No se pudo. Revisa tu internet e intenta otra vez.')));
  }
  return false;
}

/// Pregunta y confirma a mano el correo de un cliente nuevo (por si no le llega el correo).
Future<bool> confirmCustomerEmailByHand(BuildContext context,
    {required String uid, required String name}) async {
  final who = _who(name);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('¿Confirmar el correo de $who?'),
      content:
          const Text('Hazlo solo si sabes quién es (por ejemplo, te habló porque no le llega el correo). '
              'Así ya puede pedir y escribirte sin tocar el enlace.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, confirmar')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Repo.instance.confirmCustomerEmail(uid);
    messenger.showSnackBar(SnackBar(content: Text('Listo, $who ya puede pedir')));
    return true;
  } on RejectedByServer catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (_) {
    messenger
        .showSnackBar(const SnackBar(content: Text('No se pudo. Revisa tu internet e intenta otra vez.')));
  }
  return false;
}

/// Cinta roja "🚫 Bloqueado" (en Clientes y en la bandeja del chat).
class BlockedBadge extends StatelessWidget {
  final bool short;
  const BlockedBadge({super.key, this.short = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xFFF8E1DC), borderRadius: BorderRadius.circular(10)),
        child: Text(
          short ? '🚫' : '🚫 Bloqueado',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Pan.terracota),
        ),
      );
}

/// "📧 Sin confirmar correo" (cuenta nueva que todavía no toca el enlace).
class EmailPendingBadge extends StatelessWidget {
  const EmailPendingBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(10)),
        child: const Text(
          '📧 Sin confirmar correo',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Pan.tostado),
        ),
      );
}
