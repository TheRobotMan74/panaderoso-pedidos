import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../logic/insumos_import.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../theme.dart';
import '../widgets.dart';
import 'supply_editor.dart';

/// Traer insumos, compras y recetas de la hoja de cálculo: el dueño pega el texto
/// ya preparado, revisa de qué pan es cada receta y lo guarda.
class SupplyImportPage extends StatefulWidget {
  final SupplyBook book;
  final CostBook costs;
  final List<Product> products;
  const SupplyImportPage({super.key, required this.book, required this.costs, required this.products});

  @override
  State<SupplyImportPage> createState() => _SupplyImportPageState();
}

/// La receta se guarda sin pan del catálogo, o no se trae.
const _loose = '\u0000suelta';
const _skip = '\u0000no';

class _SupplyImportPageState extends State<SupplyImportPage> {
  final _text = TextEditingController();
  SupplyImport? _data;
  String? _error;
  bool _busy = false;

  /// De qué pan es cada receta (por su lugar en la lista).
  var _target = <String>[];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain).catchError((Object _) => null);
    if (!mounted) return;
    if (clip?.text?.trim().isEmpty ?? true) {
      setState(() => _error = 'No hay nada copiado. También puedes mantener presionado el cuadro y pegar.');
      return;
    }
    _text.text = clip!.text!;
    _read();
  }

  void _read() {
    try {
      final d = SupplyImport.parse(_text.text);
      if (d.isEmpty) throw const FormatException('El texto viene vacío.');
      final taken = <String>{};
      final target = <String>[];
      for (final r in d.recipes) {
        final guess = guessProduct(r.name, widget.products, taken: taken);
        if (guess != null) taken.add(guess);
        // Lo que ya se trajo (o ya tiene receta ligada) no se vuelve a pisar solo.
        final id = guess ?? _looseId(r);
        final has = widget.costs[id]?.recipe?.linked ?? false;
        target.add(has ? _skip : guess ?? _loose);
      }
      FocusScope.of(context).unfocus();
      setState(() {
        _data = d;
        _target = target;
        _error = null;
      });
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  String _looseId(ImportedRecipe r) => '$looseRecipePrefix${slugOf(r.name)}';

  /// Dos recetas para el mismo pan: hay que escoger una.
  String? get _repeated {
    final seen = <String>{};
    for (final t in _target) {
      if (t != _loose && t != _skip && !seen.add(t)) {
        return widget.products.where((p) => p.id == t).firstOrNull?.name ?? 'un pan';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final d = _data!;
    setState(() {
      _busy = true;
      _error = null;
    });
    final book = d.mergedWith(widget.book);
    final today = dateKey(DateTime.now());
    final names = {for (final p in widget.products) p.id: p.name};
    final recipes = <ItemCost>[
      for (final (i, r) in d.recipes.indexed)
        if (_target[i] != _skip)
          () {
            final id = _target[i] == _loose ? _looseId(r) : _target[i];
            return importedCost(
              r,
              id: id,
              name: names[id] ?? r.name,
              book: book,
              current: widget.costs[id],
              today: today,
            );
          }(),
    ];
    final supplies = d.newSupplies(widget.book);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Repo.instance
          .importSupplies(supplies: supplies, purchases: d.newPurchases(widget.book), recipes: recipes)
          .timeout(const Duration(seconds: 25));
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(content: Text('Listo: ${supplies.length} insumos y ${recipes.length} recetas en tu app ✓')),
      );
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Está tardando mucho. Revisa tu internet y dale otra vez: no se duplica nada.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e'.contains('permission-denied')
            ? 'Falta publicar los permisos en Firebase: corre primero el comando de Cloud Shell que viene en el PR.'
            : 'No se pudo guardar ($e).';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = _data;
    final error = _error;
    final repeated = _repeated;
    final note = error == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: SheetNote(error, background: const Color(0xFFF8E1DC), color: Pan.terracota),
          );
    final children = <Widget>[
      if (d == null) ...[
        Text(
          'Copia todo el texto del archivo con los datos de tu hoja y pégalo aquí. '
          'Van directo a tu app; solo tú los ves.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 14),
        HoneyButton(label: 'Pegar lo que copié', icon: Icons.content_paste_rounded, onPressed: _paste),
        const SizedBox(height: 14),
        TextField(
          controller: _text,
          maxLines: 6,
          minLines: 4,
          style: theme.textTheme.bodySmall,
          decoration: const InputDecoration(hintText: 'O pégalo aquí a mano'),
          onChanged: (_) => setState(() {}),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _text.text.trim().isEmpty ? null : _read,
            child: const Text('Revisar'),
          ),
        ),
      ] else ...[
        PanCard(
          color: Pan.salviaClara,
          child: Text(
            'Encontré ${d.supplies.length} insumos, ${d.purchases.length} compras y ${d.recipes.length} recetas.'
            '${_already(d)}',
            style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        const SectionTitle('¿De qué pan es cada receta?'),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Text(
            'Las que no están en tu catálogo se guardan aparte, en "Otras recetas".',
            style: theme.textTheme.bodySmall,
          ),
        ),
        for (final (i, r) in d.recipes.indexed) _recipeRow(theme, d, i, r),
        const SizedBox(height: 6),
        Text(
          'Las cantidades que tienes no vienen de la hoja: al terminar, cuéntalas una vez en Inventario.',
          style: theme.textTheme.bodySmall,
        ),
      ],
      if (d == null) ?note,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Traer datos de mi hoja')),
      body: Column(
        children: [
          Expanded(
            child: ReadableList(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              builder: (context, pad) => ListView(padding: pad, children: children),
            ),
          ),
          if (d != null)
            SafeArea(
              top: false,
              child: MaxWidth(
                maxWidth: Ancho.lectura,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (repeated != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text(
                            'Pusiste dos recetas para $repeated. Escoge una.',
                            style: theme.textTheme.bodyMedium!.copyWith(
                              color: Pan.terracota,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ?note,
                      HoneyButton(
                        label: 'Guardar en mi app',
                        icon: Icons.check_rounded,
                        busy: _busy,
                        onPressed: repeated != null ? null : _save,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _already(SupplyImport d) {
    final n = d.supplies.length - d.newSupplies(widget.book).length;
    return n == 0 ? '' : ' $n insumos ya los tenías: esos no se tocan.';
  }

  Widget _recipeRow(ThemeData theme, SupplyImport d, int i, ImportedRecipe r) {
    final per = r.recipe.perPieceOn(d.mergedWith(widget.book));
    return PanCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(r.name, style: theme.textTheme.titleSmall)),
              Text(
                '${r.recipe.pieces} pzas${per == null ? '' : ' · ${moneyCents(per)} c/u'}',
                style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: ValueKey('receta-$i'),
            initialValue: _target[i],
            isExpanded: true,
            decoration: denseField,
            items: [
              for (final p in widget.products) DropdownMenuItem(value: p.id, child: Text('Es ${p.name}')),
              const DropdownMenuItem(value: _loose, child: Text('Guardar aparte')),
              const DropdownMenuItem(value: _skip, child: Text('No traerla')),
            ],
            onChanged: (v) => setState(() => _target[i] = v ?? _skip),
          ),
        ],
      ),
    );
  }
}
