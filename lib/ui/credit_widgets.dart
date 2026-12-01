import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../logic/credit.dart';
import '../logic/schedule.dart';
import '../services/repo.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

/// "vie 28 nov".
String _day(String day) =>
    DateFormat('EEE d MMM', 'es_MX').format(parseDateKey(dayDateOf(day))).replaceAll('.', '');

/// Un movimiento del saldo: qué pasó, por qué, cuándo y cómo quedó.
class CreditMoveTile extends StatelessWidget {
  final CreditMove move;
  final bool forCustomer;
  const CreditMoveTile({super.key, required this.move, this.forCustomer = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = move;
    final plus = m.amount > 0;
    final (emoji, bg) = switch (m.kind) {
      CreditKind.added => ('💰', Pan.salviaClara),
      CreditKind.removed => ('↩️', Pan.harina),
      CreditKind.used => ('🥐', Pan.mielClara),
      CreditKind.returned => ('🔄', Pan.cieloClaro),
    };
    final details = [
      // Al cliente no se le enseña por qué se le quitó (es para el registro del dueño).
      if (m.note.isNotEmpty && !(forCustomer && m.kind == CreditKind.removed)) m.note,
      if (m.day != null && m.day!.isNotEmpty) 'Pedido del ${_day(m.day!)}',
      if (m.at != null) dateTimeLabel(m.at!),
    ];
    return PanCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
            alignment: Alignment.center,
            child: Text(emoji, style: const TextStyle(fontSize: 20)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(creditMoveTitle(m, forCustomer: forCustomer), style: theme.textTheme.titleSmall),
                for (final d in details) Text(d, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${plus ? '+' : '−'}${money(m.amount.abs())}',
                style: theme.textTheme.titleMedium!.copyWith(
                  color: plus ? Pan.salvia : Pan.terracota,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text('Quedó ${money(m.balance)}', style: theme.textTheme.bodySmall),
            ],
          ),
        ],
      ),
    );
  }
}

/// Para el cliente, arriba del catálogo: "Tienes $50 a favor". Al tocarlo ve sus
/// movimientos. No se ve nada si no tiene saldo.
class CreditBanner extends StatelessWidget {
  final String uid;
  const CreditBanner({super.key, required this.uid});

  @override
  Widget build(BuildContext context) => StreamBuilder<CustomerCredit>(
        stream: Repo.instance.credit(uid),
        builder: (context, snap) {
          final c = snap.data;
          final theme = Theme.of(context);
          return AnimatedSize(
            duration: Motion.of(context, Motion.medio),
            curve: Motion.curva,
            alignment: Alignment.topCenter,
            child: c == null || !c.hasBalance
                ? const SizedBox(width: double.infinity)
                : PanCard(
                    margin: const EdgeInsets.only(top: 12),
                    color: Pan.salviaClara,
                    onTap: () => _showMoves(context, c),
                    child: Row(
                      children: [
                        const Text('💰', style: TextStyle(fontSize: 28)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tienes ${money(c.balance)} a favor',
                                style: theme.textTheme.titleMedium!.copyWith(color: Pan.salvia),
                              ),
                              Text('Se descuenta solo en tu siguiente pedido.',
                                  style: theme.textTheme.bodySmall),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: Pan.salvia),
                      ],
                    ),
                  ),
          );
        },
      );

  void _showMoves(BuildContext context, CustomerCredit c) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Tu saldo a favor: ${money(c.balance)}',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Es dinero tuyo que ya tenemos. Al hacer tu siguiente pedido se descuenta solo; '
                  'si sobra, se queda para el que sigue.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                for (final m in c.newestFirst.take(10)) CreditMoveTile(move: m, forCustomer: true),
              ],
            ),
          ),
        ),
      );
}
