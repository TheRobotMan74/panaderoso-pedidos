import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/schedule.dart';
import '../../services/repo.dart';
import '../theme.dart';
import '../widgets.dart';

/// Cajita de texto compacta (varias por renglón).
const denseField = InputDecoration(
  isDense: true,
  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
);

/// Solo números, punto y coma.
final numberInput = <TextInputFormatter>[
  FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
  LengthLimitingTextInputFormatter(10),
];

final wholeInput = <TextInputFormatter>[
  FilteringTextInputFormatter.digitsOnly,
  LengthLimitingTextInputFormatter(4),
];

const numberKeyboard = TextInputType.numberWithOptions(decimal: true);

/// Cajita para un número. Al tocarla se selecciona lo que ya traía, para que
/// escribir "2" sobre un "1" dé 2 y no 12.
class NumberField extends StatefulWidget {
  final TextEditingController? controller;
  final InputDecoration decoration;
  final TextStyle? style;
  final TextAlign textAlign;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;

  /// Solo enteros (piezas).
  final bool whole;

  const NumberField({
    super.key,
    required this.controller,
    this.decoration = denseField,
    this.style,
    this.textAlign = TextAlign.start,
    this.textInputAction,
    this.onChanged,
    this.whole = false,
  });

  @override
  State<NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<NumberField> {
  late final _focus = FocusNode()..addListener(_selectAll);

  void _selectAll() {
    if (!_focus.hasFocus) return;
    // Después de que el toque ponga su cursor.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = widget.controller;
      if (!mounted || c == null || !_focus.hasFocus) return;
      c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    focusNode: _focus,
    keyboardType: widget.whole ? TextInputType.number : numberKeyboard,
    inputFormatters: widget.whole ? wholeInput : numberInput,
    textInputAction: widget.textInputAction,
    style: widget.style,
    textAlign: widget.textAlign,
    decoration: widget.decoration,
    onChanged: widget.onChanged,
  );
}

/// 1500 g → ("1.5", kg); 350 g → ("350", g). Para llenar una cajita con su unidad.
(String, CostUnit) splitQty(double base, CostUnit unit) {
  final u = base >= 1000 ? unit.big : unit.small;
  final t = plainNumber(base / u.factor, decimals: 3).replaceAll(',', '');
  return (t, u);
}

/// Las hojas de esta sección, con el teclado y el botón de abajo bien acomodados.
Future<T?> showPanSheet<T>(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: builder,
);

/// El relleno de una hoja: sube con el teclado y se puede deslizar.
class SheetBody extends StatelessWidget {
  final List<Widget> children;
  const SheetBody({super.key, required this.children});

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    ),
  );
}

/// kg / g / L / ml / pza, en una cajita.
class UnitPicker extends StatelessWidget {
  final CostUnit value;
  final List<CostUnit> options;
  final ValueChanged<CostUnit> onChanged;
  const UnitPicker({super.key, required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    height: 40,
    width: 68,
    padding: const EdgeInsets.only(left: 10, right: 2),
    decoration: BoxDecoration(
      color: Pan.papel,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE6D6BC)),
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<CostUnit>(
        value: options.contains(value) ? value : options.first,
        isDense: true,
        isExpanded: true,
        borderRadius: BorderRadius.circular(12),
        icon: const Icon(Icons.expand_more_rounded, size: 18, color: Pan.canela),
        style: Theme.of(context).textTheme.bodyMedium!
            .copyWith(fontWeight: FontWeight.w800, color: Pan.cacao),
        items: [for (final u in options) DropdownMenuItem(value: u, child: Text(u.label))],
        onChanged: options.length < 2
            ? null
            : (u) {
                if (u != null) onChanged(u);
              },
      ),
    ),
  );
}

/// Un recuadro de color con un mensaje (la cuenta en vivo de cada hoja).
class SheetNote extends StatelessWidget {
  final String text;
  final Color background;
  final Color color;
  const SheetNote(this.text, {super.key, this.background = Pan.mielClara, this.color = Pan.cacao});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(14)),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700, color: color),
    ),
  );
}

/// Hoja para agregar o cambiar un insumo. Regresa el insumo guardado (o null).
Future<Supply?> showSupplyEditor(
  BuildContext context, {
  required SupplyBook book,
  Supply? current,
  String name = '',
  List<String> usedBy = const [],
}) => showPanSheet<Supply>(
  context,
  (_) => SupplyEditor(book: book, current: current, initialName: name, usedBy: usedBy, now: DateTime.now()),
);

class SupplyEditor extends StatefulWidget {
  final SupplyBook book;
  final Supply? current;
  final String initialName;

  /// Panes que lo llevan en su receta (si hay, no se puede borrar).
  final List<String> usedBy;
  final DateTime now;
  const SupplyEditor({
    super.key,
    required this.book,
    this.current,
    this.initialName = '',
    this.usedBy = const [],
    required this.now,
  });

  @override
  State<SupplyEditor> createState() => _SupplyEditorState();
}

class _SupplyEditorState extends State<SupplyEditor> {
  late final Supply? _old = widget.current;
  late final _name = TextEditingController(text: _old?.name ?? widget.initialName);
  late final _pack = TextEditingController(text: _old?.packName ?? '');
  late final _size = TextEditingController();
  late final _price = TextEditingController();
  late final _min = TextEditingController();
  CostUnit _sizeUnit = CostUnit.kg;
  CostUnit _minUnit = CostUnit.kg;
  late String _category = _old?.category ?? '';

  /// El precio nuevo cuenta desde hoy (false) o también para lo ya vendido (true).
  bool _everything = false;

  double? get _oldPrice => _old == null ? null : widget.book.packPriceOf(_old.id);

  @override
  void initState() {
    super.initState();
    final s = _old;
    if (s != null) {
      final (t, u) = splitQty(s.packSize, s.unit);
      _size.text = t;
      _sizeUnit = u;
      final p = _oldPrice;
      if (p != null) _price.text = p.toStringAsFixed(2);
      if (s.minimum > 0) {
        final (m, mu) = splitQty(s.minimum, s.unit);
        _min.text = m;
        _minUnit = mu;
      } else {
        _minUnit = s.unit.big;
      }
    }
    for (final c in [_name, _size, _price]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _pack, _size, _price, _min]) {
      c.dispose();
    }
    super.dispose();
  }

  double get _content => (parseMoney(_size.text) ?? 0) * _sizeUnit.factor;

  bool get _priceChanged {
    final v = parseMoney(_price.text), old = _oldPrice;
    return v != null && (old == null || (v - old).abs() >= 0.005);
  }

  /// Ya se usa en compras o recetas: cambiar de peso a piezas las descompondría.
  bool get _unitLocked =>
      _old != null &&
      (widget.usedBy.isNotEmpty || _old.count != null || widget.book.purchasesOf(_old.id).isNotEmpty);

  Supply? get _value {
    final name = _name.text.trim();
    if (name.isEmpty || _content <= 0) return null;
    final today = dateKey(widget.now);
    final at = widget.now.millisecondsSinceEpoch;
    final typed = parseMoney(_price.text);
    var prices = _old?.prices ?? const <ManualPrice>[];
    if (_priceChanged && typed != null && typed > 0) {
      final first = widget.book.pricesOf(_old?.id ?? '').isEmpty;
      final p = ManualPrice(
        date: first || _everything ? alwaysDate : today,
        at: first || _everything ? 0 : at,
        price: typed,
        content: _content,
      );
      prices = _everything
          ? [p]
          : [
              for (final x in prices)
                if (x.date != p.date) x,
              p,
            ];
    }
    return Supply(
      id: _old?.id ?? newSupplyId(name, widget.book.supplies.keys),
      name: name,
      category: _category,
      unit: _sizeUnit.small,
      packName: _pack.text.trim(),
      packSize: _content,
      prices: prices,
      minimum: (parseMoney(_min.text) ?? 0) * _minUnit.factor,
      count: _old?.count,
    );
  }

  void _save() {
    final s = _value;
    if (s == null) return;
    final messenger = ScaffoldMessenger.of(context);
    // Sin await: se guarda aunque no haya señal y se sube después.
    unawaited(
      Repo.instance.saveSupply(s).catchError((Object e) {
        messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar el insumo ($e)')));
      }),
    );
    HapticFeedback.mediumImpact();
    Navigator.pop(context, s);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('¿Quitar ${_old!.name}?'),
        content: const Text('Se quita de tu inventario. Las compras que ya anotaste se quedan en la lista.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sí, quitar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    unawaited(Repo.instance.deleteSupply(_old!.id).catchError((Object _) {}));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final duplicate = _old == null && widget.book[slugOf(_name.text)] != null;
    final bought = _old != null && widget.book.purchasesOf(_old.id).any((p) => p.perUnit != null);
    final price = parseMoney(_price.text);
    final categories = {
      ...supplyCategories,
      ...widget.book.categories.where((c) => c.isNotEmpty),
      if (_category.isNotEmpty) _category,
    };
    return SheetBody(
      children: [
        Text(_old == null ? 'Nuevo insumo' : 'Cambiar insumo', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 14),
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'Nombre',
            hintText: 'Mantequilla sin sal',
            helperText: duplicate ? 'Ya tienes un insumo con ese nombre.' : null,
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Categoría'),
          items: [
            const DropdownMenuItem(value: '', child: Text('Sin categoría')),
            for (final c in categories) DropdownMenuItem(value: c, child: Text(c)),
          ],
          onChanged: (v) => _category = v ?? '',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pack,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Cómo lo compras (opcional)', hintText: 'Barra 1 kg'),
        ),
        const SizedBox(height: 12),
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
              options: _unitLocked ? _sizeUnit.sameFamily : CostUnit.values,
              onChanged: (u) => setState(() {
                _sizeUnit = u;
                if (_minUnit.family != u.family) _minUnit = u.big;
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: Text('Cada uno cuesta', style: theme.textTheme.titleSmall)),
            SizedBox(
              width: 174,
              child: NumberField(
                controller: _price,
                decoration: denseField.copyWith(prefixText: r'$ ', hintText: '0'),
              ),
            ),
          ],
        ),
        if (bought)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Sale de tu última compra. Se cambia solo cuando anotas otra.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_oldPrice != null && _priceChanged && price != null) ...[
          const SizedBox(height: 10),
          RadioGroup<bool>(
            groupValue: _everything,
            onChanged: (x) => setState(() => _everything = x ?? false),
            child: const Column(
              children: [
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: false,
                  title: Text('Subió o bajó: cuenta desde hoy'),
                ),
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: true,
                  title: Text('Estaba mal: también para lo que ya vendiste'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: Text('Avísame si quedan menos de', style: theme.textTheme.titleSmall)),
            SizedBox(
              width: 100,
              child: NumberField(
                controller: _min,
                textAlign: TextAlign.center,
                decoration: denseField.copyWith(hintText: '—'),
              ),
            ),
            const SizedBox(width: 6),
            UnitPicker(
              value: _minUnit,
              options: _sizeUnit.sameFamily,
              onChanged: (u) => setState(() => _minUnit = u),
            ),
          ],
        ),
        const SizedBox(height: 18),
        HoneyButton(
          label: 'Guardar',
          icon: Icons.check_rounded,
          onPressed: _value == null || duplicate ? null : _save,
        ),
        if (_old != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: widget.usedBy.isEmpty
                ? TextButton(onPressed: _delete, child: const Text('Quitar este insumo'))
                : Text(
                    'Lo lleva la receta de ${widget.usedBy.join(', ')}: para quitarlo, sácalo antes de ahí.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
          ),
      ],
    );
  }
}

/// Hoja para escoger un insumo (con buscador), o agregar uno nuevo.
Future<Supply?> showSupplyPicker(
  BuildContext context, {
  required SupplyBook book,
  Set<String> hide = const {},
}) => showPanSheet<Supply>(context, (_) => SupplyPicker(book: book, hide: hide));

class SupplyPicker extends StatefulWidget {
  final SupplyBook book;

  /// Los que ya están en la receta.
  final Set<String> hide;
  const SupplyPicker({super.key, required this.book, this.hide = const {}});

  @override
  State<SupplyPicker> createState() => _SupplyPickerState();
}

class _SupplyPickerState extends State<SupplyPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _new() async {
    final s = await showSupplyEditor(context, book: widget.book, name: _search.text.trim());
    if (s != null && mounted) Navigator.pop(context, s);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = plainText(_search.text);
    final list = [
      for (final s in widget.book.byName)
        if (!widget.hide.contains(s.id) && plainText(s.name).contains(q)) s,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  controller: _search,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Buscar insumo',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  children: [
                    for (final s in list)
                      ListTile(
                        title: Text(s.name, style: theme.textTheme.titleSmall),
                        subtitle: Text(supplyPriceLabel(widget.book, s)),
                        onTap: () => Navigator.pop(context, s),
                      ),
                    ListTile(
                      leading: const Icon(Icons.add_rounded, color: Pan.caramelo),
                      title: Text(
                        _search.text.trim().isEmpty
                            ? 'Agregar un insumo nuevo'
                            : 'Agregar "${_search.text.trim()}"',
                        style: theme.textTheme.titleSmall!.copyWith(color: Pan.caramelo),
                      ),
                      onTap: _new,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "$100 · Barra 1 kg", o "Sin precio · Barra 1 kg".
String supplyPriceLabel(SupplyBook book, Supply s) {
  final p = book.packPriceOf(s.id);
  return '${p == null ? 'Sin precio' : moneyCents(p)} · ${s.packLabel}';
}
