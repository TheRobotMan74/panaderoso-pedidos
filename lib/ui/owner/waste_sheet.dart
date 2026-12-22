import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/insumos.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';
import 'supply_editor.dart';

/// Hoja para anotar pan que se horneó y no se vendió: baja sus insumos.
class WasteSheet extends StatefulWidget {
  /// Panes con receta (id y nombre).
  final List<({String id, String name})> breads;
  final List<Waste> waste;

  /// Lo que sobró del último mercadito, si no se ha anotado.
  final ({Market market, Map<String, int> left})? leftover;
  final DateTime now;
  const WasteSheet({
    super.key,
    required this.breads,
    this.waste = const [],
    this.leftover,
    required this.now,
  });

  @override
  State<WasteSheet> createState() => _WasteSheetState();
}

class _WasteSheetState extends State<WasteSheet> {
  final _qty = <String, int>{};

  /// Se llenó con lo que sobró del mercadito.
  bool _fromMarket = false;

  int get _total => _qty.values.fold(0, (a, b) => a + b);

  void _fill() => setState(() {
    final left = widget.leftover!.left;
    _fromMarket = true;
    for (final b in widget.breads) {
      if ((left[b.id] ?? 0) > 0) _qty[b.id] = left[b.id]!;
    }
  });

  void _save() {
    final m = _fromMarket ? widget.leftover?.market : null;
    final w = Waste(
      id: '',
      date: m?.date ?? dateKey(widget.now),
      at: widget.now.millisecondsSinceEpoch,
      pieces: {
        for (final e in _qty.entries)
          if (e.value > 0) e.key: e.value,
      },
      names: {for (final b in widget.breads) b.id: b.name},
      marketId: m?.id,
    );
    final messenger = ScaffoldMessenger.of(context);
    unawaited(
      Repo.instance.addWaste(w).catchError((Object e) {
        messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar ($e)')));
      }),
    );
    HapticFeedback.mediumImpact();
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(content: Text(w.total == 1 ? 'Anotado: 1 pan ✓' : 'Anotados: ${w.total} panes ✓')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final left = widget.leftover;
    final leftTotal = left == null ? 0 : widget.breads.fold(0, (s, b) => s + (left.left[b.id] ?? 0));
    final recent = [...widget.waste]..sort((a, b) => b.at.compareTo(a.at));
    return SheetBody(
      children: [
        Text('Pan que no se vendió', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Lo que horneaste y no salió (se quemó, te lo comiste, sobró). También gastó insumos, '
          'así que los bajo del inventario. No lo anotes si lo vas a vender después.',
          style: theme.textTheme.bodyMedium,
        ),
        if (leftTotal > 0 && !_fromMarket) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: const Text('🧺'),
              label: Text('Poner lo que sobró de ${left!.market.title} ($leftTotal)'),
              onPressed: _fill,
            ),
          ),
        ],
        const SizedBox(height: 10),
        for (final b in widget.breads)
          Row(
            children: [
              SizedBox(width: 34, child: Text(productArt(b.name).$1, style: const TextStyle(fontSize: 22))),
              Expanded(child: Text(b.name, style: theme.textTheme.titleSmall)),
              IconButton(
                tooltip: 'Quitar uno',
                onPressed: (_qty[b.id] ?? 0) == 0 ? null : () => setState(() => _qty[b.id] = _qty[b.id]! - 1),
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              SizedBox(
                width: 32,
                child: Text(
                  '${_qty[b.id] ?? 0}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Agregar uno',
                onPressed: () => setState(() => _qty[b.id] = (_qty[b.id] ?? 0) + 1),
                icon: const Icon(Icons.add_circle_outline_rounded, color: Pan.caramelo),
              ),
            ],
          ),
        const SizedBox(height: 14),
        HoneyButton(
          label: _total == 0 ? 'Guardar' : 'Guardar ($_total)',
          icon: Icons.check_rounded,
          onPressed: _total == 0 ? null : _save,
        ),
        if (recent.isNotEmpty) ...[
          const SectionTitle('Ya anotado'),
          for (final w in recent.take(5))
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${capitalize(dayLabel(w.date))}: '
                    '${[for (final e in w.pieces.entries) '${e.value} ${w.names[e.key] ?? ''}'.trim()].join(', ')}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Borrar',
                  onPressed: () {
                    unawaited(Repo.instance.deleteWaste(w.id).catchError((Object _) {}));
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.delete_outline_rounded, color: Pan.canela),
                ),
              ],
            ),
        ],
      ],
    );
  }
}
