import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/inventory.dart';
import '../../logic/schedule.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'supply_editor.dart';

/// Contar lo que hay de cada insumo. Lo que se deja vacío no se toca.
class SupplyCountPage extends StatefulWidget {
  final Inventory inventory;

  /// Días con pan por entregar de mañana en adelante (ver [bakeAheadDays]).
  final List<String> ahead;

  /// Contar solo este insumo.
  final String? only;
  final DateTime now;
  const SupplyCountPage({
    super.key,
    required this.inventory,
    this.ahead = const [],
    this.only,
    required this.now,
  });

  @override
  State<SupplyCountPage> createState() => _SupplyCountPageState();
}

class _SupplyCountPageState extends State<SupplyCountPage> {
  late final List<SupplyStock> _items = [
    for (final s in widget.inventory.items)
      if (widget.only == null || s.supply.id == widget.only) s,
  ];
  late final Map<String, TextEditingController> _text = {
    for (final s in _items) s.supply.id: TextEditingController()..addListener(() => setState(() {})),
  };
  late final Map<String, CostUnit> _unit = {
    for (final s in _items) s.supply.id: s.supply.packSize >= 1000 ? s.supply.unit.big : s.supply.unit,
  };

  /// Hasta qué día ya está horneado. Con pan para los próximos días hay que
  /// decirlo: si ya se horneó, esos insumos ya no están en lo que se cuenta.
  late String? _baked = widget.ahead.isEmpty ? dateKey(widget.now) : null;

  @override
  void dispose() {
    for (final t in _text.values) {
      t.dispose();
    }
    super.dispose();
  }

  Map<String, double> get _values => {
    for (final s in _items)
      if (parseMoney(_text[s.supply.id]!.text) case final v?) s.supply.id: v * _unit[s.supply.id]!.factor,
  };

  void _save() {
    final baked = _baked, values = _values;
    if (baked == null || values.isEmpty) return;
    final at = DateTime.now().millisecondsSinceEpoch;
    final today = dateKey(widget.now);
    final messenger = ScaffoldMessenger.of(context);
    unawaited(
      Repo.instance
          .saveCounts({
            for (final e in values.entries)
              e.key: StockCount(qty: e.value, date: today, at: at, bakedThrough: baked),
          })
          .catchError((Object e) {
            messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar el conteo ($e)')));
          }),
    );
    HapticFeedback.mediumImpact();
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          values.length == 1 ? 'Listo, inventario al día ✓' : 'Contaste ${values.length} insumos ✓',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = _values.length;
    final byCategory = <String, List<SupplyStock>>{};
    for (final c in widget.inventory.book.categories) {
      final list = [
        for (final s in _items)
          if (s.supply.category.trim() == c) s,
      ];
      if (list.isNotEmpty) byCategory[c] = list;
    }
    final children = <Widget>[
      if (widget.only == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text(
            'Escribe lo que tienes ahorita. Lo que dejes vacío se queda como está. '
            'Desde aquí la app suma tus compras y resta el pan que sale.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
      if (widget.ahead.isNotEmpty) _bakedCard(theme),
      for (final MapEntry(key: c, value: list) in byCategory.entries) ...[
        if (widget.only == null) SectionTitle(c.isEmpty ? 'Otros' : c),
        PanCard(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          child: Column(
            children: [
              for (final (i, s) in list.indexed) ...[if (i > 0) const Divider(height: 1), _row(theme, s)],
            ],
          ),
        ),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Contar insumos')),
      body: Column(
        children: [
          Expanded(
            child: ReadableList(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              builder: (context, pad) => ListView(padding: pad, children: children),
            ),
          ),
          SafeArea(
            top: false,
            child: MaxWidth(
              maxWidth: Ancho.lectura,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: HoneyButton(
                  label: _baked == null && n > 0
                      ? 'Dime si ya horneaste'
                      : n == 0
                      ? 'Guardar conteo'
                      : 'Guardar conteo ($n)',
                  icon: Icons.check_rounded,
                  onPressed: n == 0 || _baked == null ? null : _save,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bakedCard(ThemeData theme) => PanCard(
    color: Pan.mielClara,
    padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('¿Ya horneaste para los próximos días?', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(
          'Si ya lo horneaste, no te lo vuelvo a restar cuando lo entregues.',
          style: theme.textTheme.bodySmall,
        ),
        RadioGroup<String>(
          groupValue: _baked,
          onChanged: (v) => setState(() => _baked = v),
          child: Column(
            children: [
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: dateKey(widget.now),
                title: const Text('Todavía no'),
              ),
              for (final d in widget.ahead)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: d,
                  title: Text('Sí, hasta lo del ${dayLabel(d)}'),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _row(ThemeData theme, SupplyStock s) {
    final id = s.supply.id;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.supply.name, style: theme.textTheme.titleSmall),
                Text(
                  s.isCounted ? 'La app dice ${qtyLabel(s.shown, s.supply.unit)}' : s.supply.packLabel,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 84,
            child: NumberField(
              controller: _text[id],
              textInputAction: TextInputAction.next,
              textAlign: TextAlign.center,
              decoration: denseField.copyWith(hintText: '—'),
            ),
          ),
          const SizedBox(width: 6),
          UnitPicker(
            value: _unit[id]!,
            options: s.supply.unit.sameFamily,
            onChanged: (u) => setState(() => _unit[id] = u),
          ),
        ],
      ),
    );
  }
}
