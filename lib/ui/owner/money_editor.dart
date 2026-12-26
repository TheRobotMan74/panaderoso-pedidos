import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/money.dart';
import '../../logic/schedule.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_calendar.dart';
import 'purchases_page.dart';
import 'supply_editor.dart';

/// "+$1,250" o "−$500".
String signedMoney(double v) => v < 0 ? '−${moneyCents(-v)}' : '+${moneyCents(v)}';

/// Verde para lo que entra (con contraste de sobra sobre el papel) y terracota para lo que sale.
const moneyInColor = Color(0xFF4C7A3D);
const moneyOutColor = Pan.terracota;

Color moneyColor(MoneyKind k) => k == MoneyKind.ingreso ? moneyInColor : moneyOutColor;

/// Hoja para anotar (o corregir) cualquier gasto o ingreso.
Future<void> showMoneyEditor(
  BuildContext context, {
  required SupplyBook book,
  required CostBook costs,
  required List<Movement> history,
  MoneyScope? scope,
  Movement? current,
}) => showPanSheet<void>(
  context,
  (_) => MoneyEditor(
    book: book,
    costs: costs,
    history: history,
    scope: scope,
    current: current,
    now: DateTime.now(),
  ),
);

/// Se escribe "gasolina 500" y lo demás se llena solo: el monto, si entró o salió, de
/// quién es y la categoría (aprende de lo que ya se anotó). Todo se puede cambiar.
///
/// Un gasto puede traer insumos: cada uno se guarda como compra (sube el inventario y
/// pone el precio nuevo) y lo que sobra del ticket se queda como gasto.
class MoneyEditor extends StatefulWidget {
  final SupplyBook book;
  final CostBook costs;

  /// Lo que ya se anotó (para aprender y para "lo que más repites").
  final List<Movement> history;

  /// Si estaba viendo solo Panadería o Personal, se empieza en ese.
  final MoneyScope? scope;
  final Movement? current;
  final DateTime now;
  const MoneyEditor({
    super.key,
    required this.book,
    required this.costs,
    this.history = const [],
    this.scope,
    this.current,
    required this.now,
  });

  @override
  State<MoneyEditor> createState() => _MoneyEditorState();
}

class _MoneyEditorState extends State<MoneyEditor> {
  late final Movement? _old = widget.current;
  late final _text = TextEditingController(text: _old?.concept ?? '');
  late final _amount = TextEditingController(text: _old == null ? '' : _plain(_old.amount));
  final _focus = FocusNode();

  /// Con los insumos nuevos y los del ticket (para el precio y "¿cuánto te quedaba?").
  late SupplyBook _book = widget.book;
  late List<Movement> _history = widget.history;
  final _lines = <TicketLine>[];

  late MoneyKind _kind = _old?.kind ?? MoneyKind.gasto;
  late MoneyScope _scope = _old?.scope ?? widget.scope ?? MoneyScope.personal;
  late String _category = _old?.category ?? otherCategory;
  late String _date = _old?.date ?? dateKey(widget.now);

  /// Lo que ya escogió a mano no se vuelve a adivinar.
  late bool _amountSet = _old != null;
  late bool _kindSet = _old != null;
  late bool _scopeSet = _old != null || widget.scope != null;
  late bool _categorySet = _old != null;
  bool _calendar = false;
  bool _allCategories = false;

  /// Lo último que se guardó con "Guardar y anotar otro".
  String? _saved;

  static String _plain(double v) => plainNumber(v).replaceAll(',', '');

  @override
  void dispose() {
    _text.dispose();
    _amount.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---------- Lo que se entiende ----------

  /// El concepto sin el monto. Al corregir, tal como está escrito.
  String get _concept => _old != null ? _text.text.trim() : readQuickNote(_text.text).concept;

  void _typed(String text) => setState(() {
    if (!_amountSet) {
      final a = readQuickNote(text).amount;
      _amount.text = a == null ? '' : _plain(a);
    }
    _guess();
  });

  void _guess() {
    if (_text.text.trim().isEmpty) {
      if (!_categorySet) _category = otherCategory;
      return;
    }
    // Con insumos ya agregados, la categoría es la de lo demás del ticket.
    final g = guessMoney(_text.text, _history, book: _lines.isEmpty ? _book : null);
    if (!_kindSet) _kind = g.kind;
    if (!_scopeSet) _scope = g.scope;
    // La categoría adivinada es de un gasto o de un ingreso: solo sirve para ese.
    if (!_categorySet) _category = g.kind == _kind ? g.category : otherCategory;
  }

  double get _inLines => _lines.fold(0, (s, l) => s + l.purchase.total);

  /// El total: lo escrito o, si no hay, lo que suman los insumos.
  double get _total {
    final v = parseMoney(_amount.text);
    return v == null || v <= 0 ? _inLines : v;
  }

  /// Lo que no es insumo.
  double get _rest => ((_total - _inLines) * 100).round() / 100;

  bool get _valid => _total > 0 && _rest >= 0;

  // ---------- Cambios ----------

  void _setKind(MoneyKind k) => setState(() {
    if (k == _kind) return;
    _kind = k;
    _kindSet = true;
    _allCategories = false;
    if (!categoriesOf(k).containsKey(_category)) {
      _category = otherCategory;
      _categorySet = false;
      _guess();
    }
  });

  void _repeat(Movement m) => setState(() {
    _text.text = m.concept;
    _amount.text = _plain(m.amount);
    _kind = m.kind;
    _scope = m.scope;
    _category = m.category;
    _amountSet = _kindSet = _scopeSet = _categorySet = true;
  });

  Future<void> _addSupply([Supply? s]) async {
    final line = await showTicketLineEditor(
      context,
      book: _book,
      costs: widget.costs,
      supply: s,
      // En un ticket con más cosas, lo que costó el insumo se escribe: no es el total.
      total: s != null && _lines.isEmpty && isOnlySupply(_concept, s) ? _total : null,
    );
    if (line == null || !mounted) return;
    setState(() {
      _kind = MoneyKind.gasto;
      _lines.add(line);
      final counted = line.before == null ? line.supply : line.supply.copyWith(count: line.before);
      _book = SupplyBook(
        supplies: [
          for (final x in _book.supplies.values)
            if (x.id != counted.id) x,
          counted,
        ],
        purchases: _book.purchases,
      );
      _guess();
    });
  }

  void _removeLine(TicketLine l) => setState(() {
    _lines.remove(l);
    _guess();
    // Si también traía lo que quedaba, se vuelve a preguntar.
    if (l.before != null) {
      _book = SupplyBook(
        supplies: [
          for (final x in _book.supplies.values)
            if (x.id != l.supply.id) x,
          l.supply,
        ],
        purchases: _book.purchases,
      );
    }
  });

  Future<void> _newCategory() async {
    final name = await showDialog<String>(context: context, builder: (_) => const _CategoryDialog());
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() {
      _category = capitalize(name.trim());
      _categorySet = true;
    });
  }

  void _save({bool another = false}) {
    if (!_valid) return;
    final repo = Repo.instance;
    final concept = capitalize(_concept);
    final (movement: m, :lines) = composeTicket(
      kind: _kind,
      scope: _scope,
      concept: concept,
      category: _category,
      date: _date,
      total: _total,
      lines: _lines,
      book: _book,
      at: DateTime.now().millisecondsSinceEpoch,
      newMovementId: repo.newMovementId,
      newPurchaseId: repo.newPurchaseId,
      current: _old,
    );
    final messenger = ScaffoldMessenger.of(context);
    void failed(Object e) => messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$e'.contains('permission-denied')
              ? 'No se guardó: falta publicar los permisos en Firebase'
              : 'No se pudo guardar ($e)',
        ),
      ),
    );
    // Sin await: se guarda aunque no haya señal y se sube después.
    unawaited(repo.saveTicket(movement: m, lines: lines, replaces: _old?.id).catchError(failed));
    HapticFeedback.mediumImpact();

    final total = _kind == MoneyKind.ingreso ? _total : -_total;
    final what = concept.isNotEmpty ? concept : (m?.category ?? lines.first.supply.name);
    if (!another) Navigator.pop(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '${signedMoney(total)} · $what ✓'
            '${lines.isEmpty ? '' : '\n${lines.length == 1 ? '1 insumo sumado' : '${lines.length} insumos sumados'} a tu inventario'}',
          ),
          action: _old != null
              ? null
              : SnackBarAction(
                  label: 'Deshacer',
                  onPressed: () => unawaited(repo.deleteTicket(movement: m, lines: lines).catchError(failed)),
                ),
        ),
      );
    if (!another) return;
    setState(() {
      _saved = '✓ ${signedMoney(total)} · $what';
      if (m != null) _history = [..._history, m];
      _book = SupplyBook(
        supplies: _book.supplies.values,
        purchases: [..._book.purchases, for (final l in lines) l.purchase],
      );
      _lines.clear();
      _text.clear();
      _amount.clear();
      _kind = MoneyKind.gasto;
      _category = otherCategory;
      _amountSet = _kindSet = _categorySet = _allCategories = false;
      _scopeSet = widget.scope != null;
      if (widget.scope case final s?) _scope = s;
    });
    _focus.requestFocus();
  }

  void _delete() {
    final m = _old!;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(Repo.instance.deleteMovement(m.id).catchError((Object _) {}));
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('Se quitó: ${m.title}'),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () => unawaited(Repo.instance.saveMovement(m).catchError((Object _) {})),
        ),
      ),
    );
  }

  // ---------- Pantalla ----------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    final frequent = _old == null && _text.text.trim().isEmpty && _amount.text.isEmpty && _lines.isEmpty
        ? frequentMovements(_history, widget.now)
        : const <Movement>[];
    final added = {for (final l in _lines) l.supply.id};
    final likely = _kind == MoneyKind.gasto
        ? [
            for (final s in suppliesLike(_concept, _book))
              if (!added.contains(s.id)) s,
          ]
        : const <Supply>[];
    final color = moneyColor(_kind);
    final justSupplies = _lines.isNotEmpty && _rest <= 0;
    Widget label(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
      child: Text(t, style: theme.textTheme.titleSmall),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _old == null ? 'Anotar' : 'Corregir',
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                        MoneySegments<MoneyKind>(
                          value: _kind,
                          options: const {MoneyKind.gasto: 'Gasto', MoneyKind.ingreso: 'Ingreso'},
                          color: moneyColor,
                          onChanged: _setKind,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _text,
                      focusNode: _focus,
                      autofocus: _old == null,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [LengthLimitingTextInputFormatter(120)],
                      style: theme.textTheme.titleMedium!.copyWith(fontSize: 18),
                      decoration: InputDecoration(
                        labelText: _old == null ? 'Qué y cuánto' : 'Qué fue',
                        hintText: _kind == MoneyKind.gasto ? 'gasolina 500' : 'sueldo 4000',
                      ),
                      onChanged: _typed,
                    ),
                    if (_saved != null && _text.text.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                        child: Text(
                          _saved!,
                          style: theme.textTheme.bodyMedium!.copyWith(
                            fontWeight: FontWeight.w800,
                            color: moneyInColor,
                          ),
                        ),
                      ),
                    if (frequent.isNotEmpty) ...[
                      label('Lo que más repites'),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final m in frequent)
                            ActionChip(
                              label: Text(
                                '${categoryEmoji(m.category, m.kind)} ${m.title} ${moneyCents(m.amount)}',
                              ),
                              onPressed: () => _repeat(m),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          _kind == MoneyKind.gasto ? r'−$' : r'+$',
                          style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: color),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Semantics(
                            label: 'Cuánto',
                            child: NumberField(
                              controller: _amount,
                              style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800, color: color),
                              decoration: InputDecoration(
                                hintText: _inLines > 0 ? _plain(_inLines) : '0',
                                hintStyle: TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w800,
                                  color: color.withValues(alpha: 0.35),
                                ),
                                filled: false,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                              ),
                              onChanged: (v) => setState(() => _amountSet = v.trim().isNotEmpty),
                            ),
                          ),
                        ),
                        // Con el teclado abierto no se alcanza a ver lo de abajo: aquí se ve
                        // cómo se va a guardar.
                        if (media.viewInsets.bottom > 0 && _valid && !justSupplies)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 150),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '${categoryEmoji(_category, _kind)} $_category',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(moneyScopeLabels[_scope]!, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                      ],
                    ),
                    if (likely.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('Súmalo a tu inventario:', style: theme.textTheme.bodySmall),
                          for (final s in likely)
                            ActionChip(
                              avatar: const Icon(Icons.add_rounded, size: 18, color: Pan.caramelo),
                              label: Text(s.name),
                              onPressed: () => _addSupply(s),
                            ),
                        ],
                      ),
                    ],
                    if (_lines.isNotEmpty) ...[
                      label('Insumos de este ticket'),
                      for (final l in _lines) _LineTile(line: l, onRemove: () => _removeLine(l)),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _addSupply,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Agregar otro insumo'),
                        ),
                      ),
                    ],
                    if (!justSupplies) ...[
                      label(
                        _lines.isEmpty
                            ? '¿De qué es?'
                            : 'Lo demás del ticket: ${moneyCents(_rest < 0 ? 0 : _rest)}',
                      ),
                      MoneySegments<MoneyScope>(
                        value: _scope,
                        expand: true,
                        options: {
                          for (final s in MoneyScope.values)
                            s: '${moneyScopeEmoji[s]} ${moneyScopeLabels[s]}',
                        },
                        onChanged: (s) => setState(() {
                          _scope = s;
                          _scopeSet = true;
                        }),
                      ),
                      label('Categoría'),
                      _categories(),
                    ],
                    label('¿Cuándo?'),
                    _when(),
                    if (_kind == MoneyKind.gasto && _lines.isEmpty && likely.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _addSupply,
                            icon: const Icon(Icons.inventory_2_rounded, size: 20),
                            label: const Text('Compré insumos: súmalos al inventario'),
                          ),
                        ),
                      ),
                    if (_note() case final n?) ...[
                      const SizedBox(height: 12),
                      n.bad
                          ? SheetNote(n.text, background: const Color(0xFFF8E0DA), color: Pan.terracota)
                          : SheetNote(n.text),
                    ],
                  ],
                ),
              ),
            ),
            // Guardar siempre a la vista, arriba del teclado.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
              child: HoneyButton(
                label: _valid
                    ? 'Guardar ${signedMoney(_kind == MoneyKind.ingreso ? _total : -_total)}'
                    : 'Guardar',
                icon: Icons.check_rounded,
                onPressed: _valid ? _save : null,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Center(
                child: _old == null
                    ? TextButton(
                        onPressed: _valid ? () => _save(another: true) : null,
                        child: const Text('Guardar y anotar otro'),
                      )
                    : TextButton(onPressed: _delete, child: const Text('Quitar')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _categories() {
    final all = sortedCategories(_kind, _scope, _history);
    if (!all.contains(_category)) all.insert(0, _category);
    // Pocas a la vista; la escogida siempre sale, y primero.
    final shown = _allCategories
        ? all
        : [
            _category,
            for (final c in all)
              if (c != _category) c,
          ].take(5).toList();
    return Wrap(
      spacing: 8,
      children: [
        for (final c in shown)
          ChoiceChip(
            label: Text('${categoryEmoji(c, _kind)} $c'),
            selected: c == _category,
            showCheckmark: false,
            onSelected: (_) => setState(() {
              _category = c;
              _categorySet = true;
            }),
          ),
        if (!_allCategories)
          ActionChip(label: const Text('Más…'), onPressed: () => setState(() => _allCategories = true))
        else
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 18, color: Pan.caramelo),
            label: const Text('Otra'),
            onPressed: _newCategory,
          ),
      ],
    );
  }

  Widget _when() {
    final now = widget.now;
    final today = dateKey(now), yesterday = dateKey(DateTime(now.year, now.month, now.day - 1));
    final other = _date != today && _date != yesterday;
    Widget chip(String label, bool on, VoidCallback tap) =>
        ChoiceChip(label: Text(label), selected: on, showCheckmark: false, onSelected: (_) => setState(tap));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          children: [
            chip('Hoy', _date == today, () {
              _date = today;
              _calendar = false;
            }),
            chip('Ayer', _date == yesterday, () {
              _date = yesterday;
              _calendar = false;
            }),
            chip(other ? capitalize(dayLabel(_date)) : 'Otro día', other, () => _calendar = !_calendar),
          ],
        ),
        if (_calendar)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: DayCalendar(
              first: DateTime(now.year - 1, now.month, now.day),
              last: now,
              picked: {_date},
              repartos: const {},
              initialMonth: parseDateKey(_date),
              onToggle: (d) => setState(() {
                _date = d;
                _calendar = false;
              }),
            ),
          ),
      ],
    );
  }

  /// El recuadro de abajo: lo que va a pasar, o un aviso.
  ({String text, bool bad})? _note() {
    if (_lines.isNotEmpty) {
      if (_rest < 0) {
        return (
          text:
              'Los insumos suman ${moneyCents(_inLines)}, más que los ${moneyCents(_total)} del ticket. '
              'Revisa el total.',
          bad: true,
        );
      }
      final stock = [
        for (final l in _lines) '+${qtyLabel(l.purchase.qty, l.supply.unit)} de ${l.supply.name}',
      ].join(', ');
      return (
        text:
            'A tu inventario: $stock.\n'
            '${moneyCents(_inLines)} de insumos'
            '${_rest > 0 ? ' y ${moneyCents(_rest)} de ${_category.toLowerCase()} (${moneyScopeLabels[_scope]!.toLowerCase()})' : ''}. '
            'Nada se cuenta doble.',
        bad: false,
      );
    }
    final bread = RegExp(r'\b(pan|panes|donas?|conchas?|chocolatin(es)?|croissants?)\b');
    if (_kind == MoneyKind.ingreso &&
        _old == null &&
        (_scope == MoneyScope.panaderia || bread.hasMatch(plainText(_text.text)))) {
      return (
        text:
            'El pan que cobras en la app y en el mercadito ya entra solo. Si alguien te compró pan '
            'por fuera, anótalo en Pedidos → Pedido sin app: así también baja tu inventario.',
        bad: false,
      );
    }
    return null;
  }
}

/// Dos o tres opciones en una pastilla (Gasto | Ingreso, Panadería | Personal).
class MoneySegments<T> extends StatelessWidget {
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  /// Color del texto escogido.
  final Color Function(T)? color;

  /// Ocupa todo el ancho.
  final bool expand;
  const MoneySegments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.color,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(16)),
    child: Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (final MapEntry(key: v, value: label) in options.entries)
          if (expand) Expanded(child: _segment(context, v, label)) else _segment(context, v, label),
      ],
    ),
  );

  Widget _segment(BuildContext context, T v, String label) {
    final on = v == value;
    return Semantics(
      button: true,
      selected: on,
      child: Pressable(
        onTap: () => onChanged(v),
        haptic: true,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.rapido),
          curve: Motion.curva,
          padding: EdgeInsets.symmetric(vertical: 9, horizontal: expand ? 4 : 14),
          decoration: BoxDecoration(
            color: on ? Pan.papel : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: on
                ? const [BoxShadow(color: Color(0x147A4A12), blurRadius: 8, offset: Offset(0, 2))]
                : null,
          ),
          alignment: expand ? Alignment.center : null,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: on ? (color?.call(v) ?? Pan.caramelo) : Pan.canela,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  final TicketLine line;
  final VoidCallback onRemove;
  const _LineTile({required this.line, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = line.purchase;
    final what = p.packs == 1
        ? qtyLabel(p.packSize, line.supply.unit)
        : '${plainNumber(p.packs)} × ${qtyLabel(p.packSize, line.supply.unit)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          const SizedBox(width: 32, child: Text('📦', style: TextStyle(fontSize: 20))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.supply.name, style: theme.textTheme.titleSmall),
                Text(what, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Text(moneyCents(p.total), style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800)),
          IconButton(
            tooltip: 'Quitar ${line.supply.name}',
            onPressed: onRemove,
            icon: const Icon(Icons.close_rounded, size: 20, color: Pan.canela),
          ),
        ],
      ),
    );
  }
}

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog();

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Otra categoría'),
    content: TextField(
      controller: _name,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [LengthLimitingTextInputFormatter(24)],
      decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Mascotas'),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
      FilledButton(onPressed: () => Navigator.pop(context, _name.text), child: const Text('Usar')),
    ],
  );
}
