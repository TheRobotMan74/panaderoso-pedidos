import 'package:material_ui/material_ui.dart';

/// Campo de contraseña con ojito a la derecha para ver lo que escribiste.
///
/// - Mantener presionado el ojito: se ve la contraseña mientras el dedo esté encima y se
///   vuelve a tapar al soltar.
/// - Un toque rápido: la deja visible hasta que se vuelva a tocar (para quien no sabe que
///   se puede mantener presionado).
class PasswordField extends StatefulWidget {
  final TextEditingController controller;
  final String labelText;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;

  const PasswordField({
    super.key,
    required this.controller,
    this.labelText = 'Contraseña',
    this.autofillHints = const [AutofillHints.password],
    this.onSubmitted,
    this.enabled = true,
  });

  @override
  State<PasswordField> createState() => PasswordFieldState();
}

class PasswordFieldState extends State<PasswordField> {
  /// El dedo está encima del ojito.
  bool _holding = false;

  /// Se dejó visible con un toque rápido.
  bool _sticky = false;

  bool get visible => _holding || _sticky;

  // El dedo (o el mouse) baja sobre el ojito: se ve de inmediato.
  void _down(PointerDownEvent _) => setState(() => _holding = true);

  // Al soltar o si el sistema cancela el toque, se tapa (salvo que se haya dejado visible).
  void _up(PointerEvent _) => setState(() => _holding = false);

  /// Solo llega con un toque rápido (o desde el lector de pantalla/teclado): al mantener
  /// presionado gana el `onLongPress` de abajo y este no se llama.
  void _toggle() => setState(() => _sticky = !_sticky);

  @override
  Widget build(BuildContext context) {
    final show = visible;
    return TextField(
      controller: widget.controller,
      enabled: widget.enabled,
      obscureText: !show,
      // Que el teclado no aprenda ni sugiera la contraseña cuando está visible.
      enableSuggestions: false,
      autocorrect: false,
      autofillHints: widget.autofillHints,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.labelText,
        prefixIcon: const Icon(Icons.lock_outline_rounded),
        suffixIcon: Listener(
          onPointerDown: widget.enabled ? _down : null,
          onPointerUp: _up,
          onPointerCancel: _up,
          // Se queda con el "mantener presionado": así no cuenta como toque rápido y el campo
          // de texto no saca su menú de Pegar/Seleccionar.
          child: GestureDetector(
            onLongPress: widget.enabled ? () {} : null,
            // Sin tooltip: en Android sale al mantener presionado y taparía el campo.
            child: IconButton(
              key: const ValueKey('ver-contrasena'),
              onPressed: widget.enabled ? _toggle : null,
              icon: Icon(
                show ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                // Lo que dice el lector de pantalla.
                semanticLabel: show ? 'Ocultar contraseña' : 'Ver contraseña',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
