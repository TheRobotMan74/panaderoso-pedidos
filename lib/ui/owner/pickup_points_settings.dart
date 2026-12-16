import 'package:material_ui/material_ui.dart';

import '../../models.dart';
import '../../services/repo.dart';
import '../location_picker_page.dart';
import '../theme.dart';

/// Ajustes → Entrega especial: tus lugares guardados (Acuity, FIME…). Con el
/// switch prendido, el cliente lo puede elegir en "Entregar en" cualquier día a
/// domicilio, además de su casa o sus otras direcciones. Se guarda al momento
/// (no hace falta el botón Guardar de abajo).
class PickupPointsSettings extends StatelessWidget {
  const PickupPointsSettings({super.key});

  Future<void> _toggle(BuildContext context, PickupPoint p, bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Repo.instance.updatePickupPoint(p, p.copyWith(forCustomers: on));
      messenger.showSnackBar(SnackBar(
        content: Text(on
            ? 'Listo: los clientes ya pueden elegir "Entrega especial en ${p.name}" ✓'
            : '${p.name} ya no sale al pedir (sigue guardado para tus días especiales)'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('No se pudo guardar. Intenta de nuevo. ($e)')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StreamBuilder<List<PickupPoint>>(
      stream: Repo.instance.pickupPoints(),
      builder: (context, snap) {
        final points = snap.data ?? const <PickupPoint>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Prende un lugar y el cliente lo puede elegir al pedir cualquier día a domicilio, '
              'además de su casa o sus otras direcciones ("Entrega especial en Acuity"). '
              'No se cobra envío, el pan de bienvenida no aplica (sí cuenta para la lealtad) '
              'y le avisamos cuando vas llegando.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            if (snap.hasData && points.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Todavía no tienes lugares guardados. Se guardan solos al abrir un día Especial, '
                  'o agrégalo aquí.',
                  style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela),
                ),
              ),
            for (final p in points)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.location_on_rounded, color: p.forCustomers ? Pan.caramelo : Pan.canela),
                title: Text(p.name, style: theme.textTheme.titleSmall),
                subtitle: Text(
                  [
                    p.forCustomers ? 'Los clientes lo pueden elegir' : 'Solo en tus días especiales',
                    if (p.notes.isNotEmpty) p.notes,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall!.copyWith(
                    color: p.forCustomers ? Pan.tostado : Pan.canela,
                    fontWeight: p.forCustomers ? FontWeight.w700 : null,
                  ),
                ),
                onTap: () => showPickupPointEditor(context, existing: p),
                trailing: Switch(
                  value: p.forCustomers,
                  onChanged: (v) => _toggle(context, p, v),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => showPickupPointEditor(context),
                icon: const Icon(Icons.add_location_alt_rounded),
                label: const Text('Agregar lugar'),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Hoja para agregar o cambiar un lugar guardado (nombre, mapa, indicaciones y si
/// los clientes lo pueden elegir). Guarda al tocar "Guardar".
Future<void> showPickupPointEditor(BuildContext context, {PickupPoint? existing}) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _PickupPointEditor(existing: existing),
    );

class _PickupPointEditor extends StatefulWidget {
  final PickupPoint? existing;
  const _PickupPointEditor({this.existing});

  @override
  State<_PickupPointEditor> createState() => _PickupPointEditorState();
}

class _PickupPointEditorState extends State<_PickupPointEditor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late double? _lat = widget.existing?.lat;
  late double? _lng = widget.existing?.lng;
  late bool _forCustomers = widget.existing?.forCustomers ?? true;
  String _mapAddress = '';
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickOnMap() async {
    final picked = await Navigator.push<PickedLocation>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerPage(
          lat: _lat,
          lng: _lng,
          title: '¿Dónde entregas?',
          confirmLabel: 'Aquí entrego',
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _lat = picked.lat;
      _lng = picked.lng;
      _mapAddress = picked.address;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || _lat == null || _lng == null) return;
    setState(() => _busy = true);
    final next = PickupPoint(
      name: name,
      lat: _lat!,
      lng: _lng!,
      notes: _notes.text.trim(),
      forCustomers: _forCustomers,
    );
    try {
      await Repo.instance.updatePickupPoint(widget.existing ?? next, next);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('No se pudo guardar. Intenta de nuevo. ($e)')));
    }
  }

  Future<void> _remove() async {
    final p = widget.existing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Quitar "${p.name}" de tus lugares?'),
        content: const Text('Los clientes ya no lo podrán elegir. Los días y pedidos que ya hay ahí no cambian.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, quitar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await Repo.instance.removePickupPoint(p);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = _name.text.trim().isNotEmpty && _lat != null && _lng != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.existing == null ? 'Agregar lugar' : widget.existing!.name,
                style: theme.textTheme.titleLarge),
            const SizedBox(height: 14),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre del lugar',
                hintText: 'Ej. Acuity',
                prefixIcon: Icon(Icons.location_on_rounded),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Dónde te encuentran (opcional)',
                hintText: 'Ej. Entrada principal, junto a la recepción',
                prefixIcon: Icon(Icons.sticky_note_2_outlined),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _pickOnMap,
              icon: Icon(_lat == null ? Icons.edit_location_alt : Icons.check_circle_rounded),
              label: Text(_lat == null
                  ? 'Marcar el lugar en el mapa'
                  : (_mapAddress.isEmpty ? 'Lugar marcado · cambiar' : 'Marcado: $_mapAddress')),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _forCustomers,
              onChanged: (v) => setState(() => _forCustomers = v),
              title: const Text('Los clientes lo pueden elegir cualquier día'),
              subtitle: const Text('Sale como "Entrega especial" en Entregar en, junto a su dirección'),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: ready && !_busy ? _save : null,
              icon: const Icon(Icons.check_rounded),
              label: Text(_busy ? 'Guardando…' : 'Guardar'),
            ),
            if (widget.existing != null)
              TextButton.icon(
                onPressed: _busy ? null : _remove,
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Quitar este lugar'),
              ),
          ],
        ),
      ),
    );
  }
}
