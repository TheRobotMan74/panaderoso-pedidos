import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/money.dart' show TicketLine;
import '../../logic/schedule.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_calendar.dart';
import 'supply_editor.dart';

/// "▲ 10%" en rojo si subió, "▼ 5%" en verde si bajó. Null si no se movió.
({String text, Color color})? priceMove(double? change) {
  if (change == null || change.abs() < 0.005) return null;
  final pct = (change.abs() * 100).round();
  return change > 0 ? (text: '▲ $pct%', color: Pan.terracota) : (text: '▼ $pct%', color: Pan.salvia);
}

/// Hoja para anotar (o corregir) una compra. Sube el inventario y pone el precio
/// nuevo del insumo.
Future<void> showPurchaseEditor(
  BuildContext context, {
  required SupplyBook book,
  required CostBook costs,
  Supply? supply,
  Purchase? current,
}) => showPanSheet<void>(
  context,
  (_) => PurchaseEditor(book: book, costs: costs, supply: supply, current: current, now: DateTime.now()),
);

/// La misma hoja, pero para un insumo que viene en un ticket (ver money_editor.dart):
/// no guarda nada, regresa la compra para guardarla junto con lo demás. [total] es lo
/// que falta repartir del ticket.
Future<TicketLine?> showTicketLineEditor(
  BuildContext context, {
  required SupplyBook book,
  required CostBook costs,
  Supply? supply,
  double? total,
}) => showPanSheet<TicketLine>(
  context,
  (_) => PurchaseEditor(
    book: book,
    costs: costs,
    supply: supply,
    ticket: true,
    total: total,
    now: DateTime.now(),
  ),
);

class PurchaseEditor extends StatefulWidget {
  final SupplyBook book;
  final CostBook costs;
  final Supply? supply;
  final Purchase? current;

  /// Es un insumo de un ticket: sin fecha ni tienda (las pone el ticket).
  final bool ticket;
  final double? total;
  final DateTime now;
  const PurchaseEditor({
    super.key,
    required this.book,
    required this.costs,
    this.supply,
    this.current,
    this.ticket = false,
    this.total,
    required this.now,
  });

  @override
  State<PurchaseEditor> createState() => _PurchaseEditorState();
}

class _PurchaseEditorState extends State<PurchaseEditor> {
  /// Con lo que se va anotando ("Guardar y anotar otra") y los insumos nuevos.
  late SupplyBook _book = widget.book;
  Supply? _supply;
  late String _date = widget.current?.date ?? dateKey(widget.now);
  bool _calendar = false;
  final _packs = TextEditingController();
  final _size = TextEditingController();
  final _paid = TextEditingController();
  final _before = TextEditingController();
  late final _store = TextEditingController(text: widget.current?.store ?? '');
  late final _note = TextEditingController(text: widget.current?.note ?? '');
  CostUnit _sizeUnit = CostUnit.kg;
  CostUnit _beforeUnit = CostUnit.kg;

  /// Lo que se escribe es el total (true) o el precio de cada uno (false).
  bool _isTotal = true;

  @override
  void initState() {
    super.initState();
    final c = widget.current;
    if (c != null) {
      _supply = _book[c.supplyId];
      _packs.text = plainNumber(c.packs, decimals: 3).replaceAll(',', '');
      _setSize(c.packSize, _supply?.unit ?? CostUnit.g);
      _paid.text = c.total.toStringAsFixed(2);
    } else {
      _packs.text = '1';
      if (widget.supply != null) _choose(widget.supply!);
      if (widget.total case final t? when t > 0) _paid.text = t.toStringAsFixed(2);
    }
    for (final t in [_packs, _size, _paid, _before]) {
      t.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final t in [_packs, _size, _paid, _before, _store, _note]) {
      t.dispose();
    }
    super.dispose();
  }

  void _setSize(double base, CostUnit unit) {
    final (t, u) = splitQty(base, unit);
    _size.text = t;
    _sizeUnit = u;
  }

  /// Al escoger el insumo, se llena con lo de la última compra.
  void _choose(Supply s) {
    _supply = s;
    final last = _book.purchasesOf(s.id).where((p) => p.packSize > 0).firstOrNull;
    _setSize(last?.packSize ?? s.packSize, s.unit);
    _beforeUnit = s.unit.big;
  }

  Future<void> _pick() async {
    final s = await showSupplyPicker(context, book: _book);
    if (s == null || !mounted) return;
    setState(() {
      if (_book[s.id] == null) {
        _book = SupplyBook(supplies: [..._book.supplies.values, s], purchases: _book.purchases);
      }
      _choose(s);
    });
  }

  double get _packCount => parseMoney(_packs.text) ?? 0;

  double get _total {
    final v = parseMoney(_paid.text) ?? 0;
    return _isTotal ? v : v * _packCount;
  }

  /// Nunca se ha contado: se pregunta cuánto quedaba, para empezar la cuenta.
  bool get _askBefore => widget.current == null && _supply != null && _supply!.count == null;

  Purchase? get _value {
    final s = _supply;
    final c = widget.current;
    final size = (parseMoney(_size.text) ?? 0) * _sizeUnit.factor;
    if (s == null || _packCount <= 0 || size <= 0 || _total <= 0) return null;
    return Purchase(
      id: c?.id ?? '',
      supplyId: s.id,
      supplyName: s.name,
      date: _date,
      at: c?.at ?? widget.now.millisecondsSinceEpoch,
      packs: _packCount,
      packSize: size,
      total: _total,
      store: _store.text,
      note: _note.text,
    );
  }

  void _save({bool another = false}) {
    final v = _value;
    if (v == null) return;
    final at = widget.current?.at ?? DateTime.now().millisecondsSinceEpoch;
    final p = Purchase.fromMap(widget.current?.id ?? (widget.ticket ? '' : Repo.instance.newPurchaseId()), {
      ...v.toMap(),
      'at': at,
    });
    final before = !_askBefore
        ? null
        : StockCount(
            qty: (parseMoney(_before.text) ?? 0) * _beforeUnit.factor,
            date: _date,
            at: at - 1,
            bakedThrough: _date,
          );
    if (widget.ticket) {
      HapticFeedback.selectionClick();
      Navigator.pop(context, TicketLine(supply: _supply!, purchase: p, before: before));
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    // Sin await: en la tienda puede no haber señal; se guarda y se sube después.
    unawaited(
      Repo.instance.savePurchase(p, before: before).catchError((Object e) {
        messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar la compra ($e)')));
      }),
    );
    HapticFeedback.mediumImpact();
    if (!another) {
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(content: Text('Listo: +${qtyLabel(p.qty, _supply!.unit)} de ${_supply!.name} ✓')),
      );
      return;
    }
    setState(() {
      final counted = before == null ? _supply! : _supply!.copyWith(count: before);
      _book = SupplyBook(
        supplies: [
          for (final s in _book.supplies.values)
            if (s.id != counted.id) s,
          counted,
        ],
        purchases: [..._book.purchases, p],
      );
      _supply = null;
      _packs.text = '1';
      _size.clear();
      _paid.clear();
      _before.clear();
      _note.clear();
    });
  }

  Future<void> _delete() async {
    final c = widget.current!;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(Repo.instance.deletePurchase(c.id).catchError((Object _) {}));
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('Se quitó la compra de ${c.supplyName}'),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () => unawaited(Repo.instance.savePurchase(c).catchError((Object _) {})),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _supply;
    final today = dateKey(widget.now);
    final yesterday = dateKey(DateTime(widget.now.year, widget.now.month, widget.now.day - 1));
    final other = _date != today && _date != yesterday;
    Widget chip(String label, bool on, VoidCallback tap) =>
        ChoiceChip(label: Text(label), selected: on, showCheckmark: false, onSelected: (_) => setState(tap));
    return SheetBody(
      children: [
        Text(
          widget.ticket
              ? 'Insumo del ticket'
              : widget.current == null
              ? 'Anotar compra'
              : 'Corregir compra',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 14),
        Pressable(
          onTap: widget.current == null ? _pick : null,
          child: InputDecorator(
            isEmpty: s == null,
            decoration: InputDecoration(
              labelText: '¿Qué compraste?',
              suffixIcon: widget.current == null ? const Icon(Icons.expand_more_rounded) : null,
            ),
            child: s == null
                ? null
                : Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
          ),
        ),
        if (!widget.ticket) const SizedBox(height: 10),
        if (!widget.ticket)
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
              first: DateTime(widget.now.year - 1, widget.now.month, widget.now.day),
              last: widget.now,
              picked: {_date},
              repartos: const {},
              initialMonth: parseDateKey(_date),
              onToggle: (d) => setState(() {
                _date = d;
                _calendar = false;
              }),
            ),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: Text('¿Cuántos?', style: theme.textTheme.titleSmall)),
            SizedBox(
              width: 100,
              child: NumberField(
                controller: _packs,
                textAlign: TextAlign.center,
                decoration: denseField.copyWith(hintText: '1'),
              ),
            ),
            const SizedBox(width: 74),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text('Cada uno trae', style: theme.textTheme.titleSmall)),
            SizedBox(
              width: 100,
              child: NumberField(
                controller: _size,
                textAlign: TextAlign.center,
                decoration: denseField.copyWith(hintText: '1'),
              ),
            ),
            const SizedBox(width: 6),
            UnitPicker(
              value: _sizeUnit,
              options: s == null ? CostUnit.values : s.unit.sameFamily,
              onChanged: (u) => setState(() => _sizeUnit = u),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text('¿Cuánto pagaste?', style: theme.textTheme.titleSmall)),
            SizedBox(
              width: 174,
              child: NumberField(
                controller: _paid,
                decoration: denseField.copyWith(prefixText: r'$ ', hintText: '0'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(
            spacing: 8,
            children: [
              chip('por todo', _isTotal, () => _isTotal = true),
              chip('por cada uno', !_isTotal, () => _isTotal = false),
            ],
          ),
        ),
        if (_askBefore) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('¿Cuánto te quedaba?', style: theme.textTheme.titleSmall)),
              SizedBox(
                width: 100,
                child: NumberField(
                  controller: _before,
                  textAlign: TextAlign.center,
                  decoration: denseField.copyWith(hintText: '0'),
                ),
              ),
              const SizedBox(width: 6),
              UnitPicker(
                value: _beforeUnit,
                options: s!.unit.sameFamily,
                onChanged: (u) => setState(() => _beforeUnit = u),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Antes de esta compra. Solo se pregunta una vez, porque todavía no lo cuentas.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
        if (!widget.ticket) const SizedBox(height: 12),
        if (!widget.ticket)
          TextField(
            controller: _store,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Tienda (opcional)', hintText: 'Costco'),
          ),
        if (!widget.ticket && _book.stores.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              children: [
                for (final t in _book.stores.take(4))
                  ActionChip(label: Text(t), onPressed: () => setState(() => _store.text = t)),
              ],
            ),
          ),
        const SizedBox(height: 14),
        SheetNote(_summary()),
        const SizedBox(height: 16),
        HoneyButton(
          label: widget.ticket ? 'Agregar al ticket' : 'Guardar',
          icon: Icons.check_rounded,
          onPressed: _value == null ? null : _save,
        ),
        if (!widget.ticket)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: widget.current == null
                ? TextButton(
                    onPressed: _value == null ? null : () => _save(another: true),
                    child: const Text('Guardar y anotar otra'),
                  )
                : TextButton(onPressed: _delete, child: const Text('Quitar esta compra')),
          ),
      ],
    );
  }

  /// "+20 kg a tu inventario. Cada uno a $300 (antes $250, ▲ 20%). Chocolatín: de $2.90 a $3.40."
  String _summary() {
    final v = _value, s = _supply;
    if (v == null || s == null) {
      return 'Pon cuántos compraste, cuánto trae cada uno y cuánto pagaste: '
          'el inventario sube y el costo de tus panes se actualiza solo.';
    }
    final lines = <String>['+${qtyLabel(v.qty, s.unit)} a tu inventario.'];
    final after = _book.withPurchase(v);
    final others = SupplyBook(
      supplies: _book.supplies.values,
      purchases: [
        for (final p in _book.purchases)
          if (p.id != v.id) p,
      ],
    );
    final was = others.priceOf(s.id), now = v.perUnit!;
    final move = was == null ? null : priceMove(now / was - 1);
    lines.add(
      'Cada uno a ${moneyCents(v.perPack!)}'
      '${was == null || move == null ? '' : ' (antes ${moneyCents(was * v.packSize)}, ${move.text})'}.',
    );
    final before = widget.costs.withSupplies(others), next = widget.costs.withSupplies(after);
    final moved = <String>[
      // Primero los de tu catálogo; luego las otras recetas.
      for (final loose in const [false, true])
        for (final i in widget.costs.items.values.where((i) => isLooseRecipe(i.id) == loose))
          if (i.live && (before.currentOf(i.id)! - next.currentOf(i.id)!).abs() >= 0.005)
            '${i.name}: de ${moneyCents(before.currentOf(i.id)!)} a ${moneyCents(next.currentOf(i.id)!)}',
    ];
    if (moved.isNotEmpty) {
      lines.add(
        'Lo que te cuesta cada pan:\n${moved.take(4).join('\n')}${moved.length > 4 ? '\ny ${moved.length - 4} más.' : ''}',
      );
    } else if (after.priceOf(s.id) != now) {
      lines.add('El precio de hoy no cambia: tienes una compra más nueva.');
    }
    return lines.join('\n');
  }
}

/// La lista de compras, por mes.
class PurchasesTab extends StatelessWidget {
  final SupplyBook book;
  final void Function(Purchase) onTap;
  final VoidCallback onAdd;
  final EdgeInsets padding;
  const PurchasesTab({
    super.key,
    required this.book,
    required this.onTap,
    required this.onAdd,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final months = <String, List<Purchase>>{};
    for (final p in book.purchases) {
      if (p.date.length < 7) continue;
      months.putIfAbsent(p.date.substring(0, 7), () => []).add(p);
    }
    final children = <Widget>[
      HoneyButton(label: 'Anotar compra', icon: Icons.add_rounded, onPressed: onAdd),
      if (months.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 24),
          child: EmptyState(
            title: 'Todavía no hay compras',
            message:
                'Anota lo que compras para hornear: sube tu inventario y el costo de cada pan '
                'se actualiza con el precio nuevo.',
          ),
        ),
      for (final MapEntry(key: month, value: list) in months.entries) ...[
        SectionTitle(
          capitalize(DateFormat('MMMM y', 'es_MX').format(parseDateKey('$month-01'))),
          trailing: Text(
            money(list.fold(0.0, (s, p) => s + p.total)),
            style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo),
          ),
        ),
        PanCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final (i, p) in list.indexed) ...[
                if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
                _PurchaseRow(purchase: p, book: book, onTap: () => onTap(p)),
              ],
            ],
          ),
        ),
      ],
    ];
    return ListView.builder(
      padding: padding,
      itemCount: children.length,
      itemBuilder: (context, i) => FadeSlideIn(index: i, child: children[i]),
    );
  }
}

class _PurchaseRow extends StatelessWidget {
  final Purchase purchase;
  final SupplyBook book;
  final VoidCallback onTap;
  const _PurchaseRow({required this.purchase, required this.book, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = purchase;
    final unit = book[p.supplyId]?.unit ?? CostUnit.g;
    final move = priceMove(book.changeOf(p));
    final what = p.packs == 1
        ? qtyLabel(p.packSize, unit)
        : p.packs == p.packs.roundToDouble()
        ? '${plainNumber(p.packs)} × ${qtyLabel(p.packSize, unit)}'
        : qtyLabel(p.qty, unit);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book[p.supplyId]?.name ?? p.supplyName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    [shortDate(p.date), if (p.qty > 0) what, if (p.store.isNotEmpty) p.store].join(' · '),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  moneyCents(p.total),
                  style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w800),
                ),
                if (move != null)
                  Text(
                    move.text,
                    style: theme.textTheme.bodySmall!.copyWith(
                      fontWeight: FontWeight.w800,
                      color: move.color,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
