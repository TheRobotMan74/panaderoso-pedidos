import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/credit.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../credit_widgets.dart';
import '../widgets.dart';

/// Saldo a favor de un cliente: cuánto tiene, ponerle o quitarle, y todo lo que
/// ha pasado con su saldo (quién lo puso, cuándo, por qué y en qué pedido se usó).
/// Se le descuenta solo en su siguiente pedido; si sobra, se queda para después.
class CreditPage extends StatelessWidget {
  final String uid;
  final String name;
  const CreditPage({super.key, required this.uid, required this.name});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Saldo a favor')),
      body: StreamBuilder<CustomerCredit>(
        stream: Repo.instance.credit(uid),
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(
              title: 'No se pudo cargar el saldo',
              message: 'Revisa tu conexión e intenta de nuevo. (${snap.error})',
            );
          }
          if (!snap.hasData) return const SkeletonList(count: 3);
          final c = snap.data!;
          final moves = c.newestFirst;
          return ReadableList(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            builder: (context, pad) => ListView(
              padding: pad,
              children: [
                PanCard(
                  gradient: c.hasBalance
                      ? const LinearGradient(
                          colors: [Pan.salviaClara, Pan.papel],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleMedium!.copyWith(color: Pan.canela)),
                      const SizedBox(height: 4),
                      Text(
                        money(c.balance),
                        style: theme.textTheme.displaySmall!.copyWith(
                          color: c.hasBalance ? Pan.salvia : Pan.canela,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        c.hasBalance
                            ? 'Se le descuenta solo en su siguiente pedido. Si sobra, se queda para el otro.'
                            : 'No tiene saldo a favor.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 14),
                      HoneyButton(
                        label: c.hasBalance ? 'Poner más saldo' : 'Poner saldo a favor',
                        icon: Icons.add_rounded,
                        onPressed: () =>
                            showCreditSheet(context, uid: uid, name: name, balance: c.balance, add: true),
                      ),
                      if (c.hasBalance) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.remove_rounded),
                            label: const Text('Quitar saldo'),
                            onPressed: () => showCreditSheet(context,
                                uid: uid, name: name, balance: c.balance, add: false),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SectionTitle('Movimientos'),
                if (moves.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      'Aquí vas a ver cada vez que le pongas o quites saldo y en qué pedido lo usó.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                for (final m in moves) CreditMoveTile(move: m),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Hoja para poner ([add]) o quitar saldo, con cantidad y motivo.
Future<void> showCreditSheet(
  BuildContext context, {
  required String uid,
  required String name,
  required double balance,
  required bool add,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _CreditSheet(uid: uid, name: name, balance: balance, add: add),
    );

class _CreditSheet extends StatefulWidget {
  final String uid;
  final String name;
  final double balance;
  final bool add;
  const _CreditSheet({required this.uid, required this.name, required this.balance, required this.add});

  @override
  State<_CreditSheet> createState() => _CreditSheetState();
}

class _CreditSheetState extends State<_CreditSheet> {
  // Al quitar, empieza con todo su saldo (lo más común: ya se lo regresaste).
  late final _amount = TextEditingController(text: widget.add ? '' : widget.balance.round().toString());
  final _note = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _amount.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double? get _value {
    final v = parseCreditAmount(_amount.text);
    if (v == null) return null;
    // No se puede quitar más de lo que tiene.
    return widget.add ? v : (v > widget.balance ? null : v);
  }

  Future<void> _save() async {
    final v = _value;
    if (v == null) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final left = await Repo.instance.adjustCredit(widget.uid, widget.add ? v : -v, _note.text.trim());
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(
        content: Text(widget.add
            ? 'Listo: ${widget.name} tiene ${money(left)} a favor ✓ (le llegó un aviso)'
            : 'Listo: a ${widget.name} le quedan ${money(left)} a favor ✓'),
      ));
    } on RejectedByServer catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar. Revisa tu internet. ($e)')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final add = widget.add;
    final v = _value;
    final typed = _amount.text.trim().isNotEmpty;
    final after = v == null ? null : (add ? widget.balance + v : widget.balance - v);
    final reasons = add ? creditAddReasons : creditRemoveReasons;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(add ? 'Poner saldo a favor' : 'Quitar saldo', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                add
                    ? 'A ${widget.name} se le descuenta solo en su siguiente pedido.'
                    : '${widget.name} tiene ${money(widget.balance)} a favor.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _amount,
                autofocus: add,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(5)
                ],
                style: theme.textTheme.headlineSmall,
                decoration: InputDecoration(
                  labelText: '¿Cuánto?',
                  prefixText: r'$ ',
                  errorText: typed && v == null
                      ? (add ? 'Escribe una cantidad' : 'No puede ser más de ${money(widget.balance)}')
                      : null,
                ),
              ),
              if (!add && widget.balance >= 1) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    label: Text('Todo (${money(widget.balance)})'),
                    onPressed: () => _amount.text = widget.balance.round().toString(),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: _note,
                maxLength: 120,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: add ? 'Motivo (lo ve el cliente)' : 'Motivo (para tu registro)',
                  hintText: add
                      ? 'Ej. Transfirió 2 veces el pedido del viernes'
                      : 'Ej. Se lo regresé por transferencia',
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in reasons)
                    ActionChip(
                      label: Text(r),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        _note.value =
                            TextEditingValue(text: r, selection: TextSelection.collapsed(offset: r.length));
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (after != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Queda con ${money(after)} a favor.'
                    '${add ? ' Le llega un aviso: "💰 Tienes ${money(after)} a favor".' : ''}',
                    style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              HoneyButton(
                label: add
                    ? (v == null ? 'Poner saldo' : 'Poner ${money(v)}')
                    : (v == null ? 'Quitar saldo' : 'Quitar ${money(v)}'),
                icon: add ? Icons.savings_rounded : Icons.remove_circle_outline_rounded,
                busy: _busy,
                onPressed: v == null ? null : _save,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
