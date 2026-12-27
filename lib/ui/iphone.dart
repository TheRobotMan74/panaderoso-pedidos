import 'package:material_ui/material_ui.dart';

import '../services/device.dart';

/// Detalles para que la app se sienta como cualquier otra del iPhone.
///
/// El teclado de números del iPhone no trae botón para esconderse (en Android está el de
/// atrás): aquí se esconde al tocar fuera del cuadro de texto. En Android y en la web no
/// cambia nada.
class IphoneTouches extends StatelessWidget {
  final Widget child;
  const IphoneTouches({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!isIphoneApp) return child;
    return Actions(
      actions: {
        EditableTextTapOutsideIntent: CallbackAction<EditableTextTapOutsideIntent>(
          onInvoke: (i) {
            i.focusNode.unfocus();
            return null;
          },
        ),
      },
      child: child,
    );
  }
}
