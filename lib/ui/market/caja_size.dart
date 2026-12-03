import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../fold_store.dart';
import '../theme.dart';
import '../widgets.dart';

/// Qué tan grande se ve la caja del mercadito, guardado en este aparato
/// (cada tablet o celular tiene el suyo).
///
/// - [panes]: el tamaño de los botones de pan. Más chicos = caben más.
/// - [todo]: toda la pantalla (letras, la cuenta, Cobrar y las ventanitas).
///   Solo se aplica mientras la caja está abierta; el resto de la app no cambia.
class CajaSize {
  CajaSize._();

  static const paso = 0.05;
  static const panesMin = 0.6;
  static const panesMax = 1.4;
  static const todoMin = 0.6;
  static const todoMax = 1.3;

  static const _archivo = 'panaderoso_caja_tamano';

  static final panes = ValueNotifier<double>(1);
  static final todo = ValueNotifier<double>(1)..addListener(_apply);

  static Future<void>? _loading;
  static Timer? _saveTimer;
  static bool _noSave = false;

  /// Cuántas cajas abiertas quieren el tamaño de [todo] en la pantalla.
  static int _active = 0;

  /// Lee lo guardado (una sola vez). Si algo falla, se queda en normal.
  static Future<void> load() => _loading ??= () async {
        try {
          final raw = await FoldStore.read(name: _archivo);
          if (raw != null && raw.isNotEmpty) {
            final data = jsonDecode(raw);
            if (data is Map) {
              final p = data['panes'], t = data['todo'];
              if (p is num) panes.value = _fit(p.toDouble(), panesMin, panesMax);
              if (t is num) todo.value = _fit(t.toDouble(), todoMin, todoMax);
            }
          }
        } catch (_) {}
      }();

  /// La caja se abrió: el tamaño de [todo] se aplica a toda la pantalla.
  static void hold() {
    _active++;
    unawaited(load());
    _apply();
  }

  /// La caja se cerró: la app regresa a su tamaño normal.
  static void release() {
    _active = (_active - 1).clamp(0, 99);
    _apply();
  }

  static void setPanes(double v) {
    panes.value = _fit(v, panesMin, panesMax);
    _scheduleSave();
  }

  static void setTodo(double v) {
    todo.value = _fit(v, todoMin, todoMax);
    _scheduleSave();
  }

  /// "80 %"
  static String percent(double v) => '${(v * 100).round()} %';

  static double _fit(double v, double min, double max) =>
      ((v.clamp(min, max) / paso).round() * paso * 100).round() / 100;

  // Se cambia después del cuadro actual: la caja lo pide desde initState/dispose,
  // cuando todavía no se puede redibujar el marco de la app.
  static void _apply() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WideFrame.zoom.value = _active > 0 ? todo.value : 1;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  static void _scheduleSave() {
    if (_noSave) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        await FoldStore.write(jsonEncode({'panes': panes.value, 'todo': todo.value}), name: _archivo);
      } catch (_) {}
    });
  }

  /// Solo para pruebas: todo en normal y sin leer ni guardar archivos.
  @visibleForTesting
  static void resetForTest() {
    _saveTimer?.cancel();
    _noSave = true;
    _loading = Future.value();
    _active = 0;
    panes.value = 1;
    todo.value = 1;
    WideFrame.zoom.value = 1;
  }
}

/// Abre la hojita para cambiar el tamaño de la caja.
Future<void> showCajaSizeSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // Poco oscuro, para ver cómo queda la caja detrás mientras se mueve.
      barrierColor: const Color(0x14000000),
      builder: (_) => const CajaSizeSheet(),
    );

class CajaSizeSheet extends StatefulWidget {
  const CajaSizeSheet({super.key});

  @override
  State<CajaSizeSheet> createState() => _CajaSizeSheetState();
}

class _CajaSizeSheetState extends State<CajaSizeSheet> {
  /// Mientras se arrastra "Toda la pantalla" solo se mueve el número: si la
  /// hojita cambiara de tamaño bajo el dedo, el deslizador se escaparía.
  double? _todoDrag;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: ListenableBuilder(
          listenable: Listenable.merge([CajaSize.panes, CajaSize.todo]),
          builder: (context, _) {
            final panes = CajaSize.panes.value;
            final todo = _todoDrag ?? CajaSize.todo.value;
            final normal = CajaSize.panes.value == 1 && CajaSize.todo.value == 1;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text('Tamaño de la caja', style: theme.textTheme.headlineSmall)),
                    TextButton(
                      onPressed: normal
                          ? null
                          : () {
                              CajaSize.setPanes(1);
                              CajaSize.setTodo(1);
                            },
                      child: const Text('Volver a normal'),
                    ),
                  ],
                ),
                Text('Se guarda en este aparato.', style: theme.textTheme.bodySmall),
                const SizedBox(height: 18),
                _SizeRow(
                  emoji: '🥐',
                  title: 'Panes',
                  hint: 'Más chicos = caben más en la pantalla.',
                  value: panes,
                  min: CajaSize.panesMin,
                  max: CajaSize.panesMax,
                  onChanged: CajaSize.setPanes,
                ),
                const SizedBox(height: 14),
                _SizeRow(
                  emoji: '🖥️',
                  title: 'Toda la pantalla',
                  hint: 'Letras, la cuenta y el botón de cobrar.',
                  value: todo,
                  min: CajaSize.todoMin,
                  max: CajaSize.todoMax,
                  onChanged: CajaSize.setTodo,
                  onDrag: (v) => setState(() => _todoDrag = v),
                  onDragEnd: (v) {
                    setState(() => _todoDrag = null);
                    CajaSize.setTodo(v);
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Un renglón: título y porcentaje, y abajo [−] deslizador [+].
class _SizeRow extends StatelessWidget {
  final String emoji;
  final String title;
  final String hint;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  /// Si se dan, al arrastrar solo se avisa (y se guarda hasta soltar).
  final ValueChanged<double>? onDrag;
  final ValueChanged<double>? onDragEnd;
  const _SizeRow({
    required this.emoji,
    required this.title,
    required this.hint,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onDrag,
    this.onDragEnd,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final steps = ((max - min) / CajaSize.paso).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      decoration: BoxDecoration(color: Pan.crema, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    Text(hint, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  CajaSize.percent(value),
                  style:
                      theme.textTheme.titleLarge!.copyWith(color: Pan.caramelo, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          Row(
            children: [
              _StepButton(
                icon: Icons.remove_rounded,
                tooltip: '$title más chico',
                onTap: value <= min + 0.001 ? null : () => onChanged(value - CajaSize.paso),
              ),
              Expanded(
                child: Slider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  divisions: steps,
                  label: CajaSize.percent(value),
                  onChanged: onDrag ?? onChanged,
                  onChangeEnd: onDragEnd,
                ),
              ),
              _StepButton(
                icon: Icons.add_rounded,
                tooltip: '$title más grande',
                onTap: value >= max - 0.001 ? null : () => onChanged(value + CajaSize.paso),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  const _StepButton({required this.icon, required this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Pressable(
          onTap: onTap == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  onTap!();
                },
          scale: 0.88,
          child: AnimatedOpacity(
            opacity: onTap == null ? 0.35 : 1,
            duration: Motion.of(context, Motion.rapido),
            child: Container(
              width: 44,
              height: 44,
              decoration:
                  const BoxDecoration(color: Pan.papel, shape: BoxShape.circle, boxShadow: Pan.sombra),
              child: Icon(icon, color: Pan.cacao),
            ),
          ),
        ),
      );
}
