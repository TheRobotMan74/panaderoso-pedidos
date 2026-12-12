import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../logic/account.dart';
import '../../services/push.dart' show signOutAndForgetPush;
import '../../services/repo.dart';
import '../customer/my_orders_page.dart' show whatsAppUrl;
import '../login_page.dart' show WarmBackdrop;
import '../theme.dart';
import '../widgets.dart';

/// Pantallas que salen en lugar de la app cuando un cliente todavía no puede usarla:
/// - [VerifyEmailPage]: cuenta nueva que no ha confirmado su correo.
/// - [BlockedPage]: el dueño lo bloqueó.
/// El servidor (reglas y funciones) es el que de verdad no los deja pedir ni escribir;
/// esto es para que sepan qué pasa y qué hacer.

/// Correos que ya se mandaron solos al abrir la pantalla (para no mandar uno cada vez
/// que se abre la app).
final _autoSent = <String>{};

/// "Confirma tu correo": se manda solo el correo la primera vez y, mientras la
/// pantalla está abierta, se revisa cada ratito si ya tocó el enlace (al regresar
/// de su correo pasa sola a la app).
class VerifyEmailPage extends StatefulWidget {
  final String email;

  /// WhatsApp de la panadería, por si no le llega el correo.
  final String helpPhone;

  /// Vuelve a preguntar si ya confirmó (true = ya).
  final Future<bool> Function() check;

  /// Manda el correo otra vez.
  final Future<VerifySend> Function() send;

  /// Ya confirmó: pasa a la app.
  final VoidCallback onVerified;

  /// Mandar el correo solo al abrir (la primera vez en esta sesión).
  final bool autoSend;

  /// Cada cuánto se revisa solo (null = no se revisa solo, para pruebas y capturas).
  final Duration? pollEvery;

  const VerifyEmailPage({
    super.key,
    required this.email,
    required this.helpPhone,
    required this.check,
    required this.send,
    required this.onVerified,
    this.autoSend = true,
    this.pollEvery = const Duration(seconds: 4),
  });

  @override
  State<VerifyEmailPage> createState() => _VerifyEmailPageState();
}

class _VerifyEmailPageState extends State<VerifyEmailPage> {
  /// Espera entre un correo y otro.
  static const cooldown = Duration(seconds: 60);

  late final _lifecycle = AppLifecycleListener(onResume: _quietCheck);
  Timer? _poll;
  Timer? _tick;
  bool _firstCheck = true;
  bool _checking = false;
  bool _sending = false;
  bool _done = false;
  DateTime? _canSendAt;
  String? _note;
  bool _noteIsError = false;

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _start();
    final every = widget.pollEvery;
    if (every != null) _poll = Timer.periodic(every, (_) => _quietCheck());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final ok = await _safeCheck();
    if (!mounted || ok) return;
    setState(() => _firstCheck = false);
    if (widget.autoSend && _autoSent.add(widget.email.toLowerCase())) {
      await _send(auto: true);
    }
  }

  Future<bool> _safeCheck() async {
    bool ok;
    try {
      ok = await widget.check().timeout(const Duration(seconds: 10));
    } catch (_) {
      ok = false;
    }
    if (ok) _verified();
    return ok;
  }

  void _verified() {
    if (_done || !mounted) return;
    _done = true;
    widget.onVerified();
  }

  /// Revisión callada (cada ratito y al regresar a la app).
  Future<void> _quietCheck() async {
    if (_checking || _done || !mounted) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _checking = true;
    await _safeCheck();
    _checking = false;
  }

  Future<void> _confirmPressed() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _note = null;
    });
    final ok = await _safeCheck();
    if (!mounted || ok) return;
    setState(() {
      _checking = false;
      _noteIsError = true;
      _note = 'Todavía no se ve confirmado. Abre el correo de Panaderoso y toca '
          '“Confirmar mi correo”. Luego regresa aquí.';
    });
  }

  Future<void> _send({bool auto = false}) async {
    if (_sending) return;
    setState(() => _sending = true);
    String? note;
    var error = false;
    try {
      switch (await widget.send()) {
        case VerifySend.sent:
          note = auto ? null : 'Listo, te lo mandamos otra vez. Puede tardar unos minutos.';
        case VerifySend.wait:
          note = 'Ya te mandamos varios correos hace poco. Búscalo en tu bandeja '
              '(también en Spam o Promociones) o pide otro en un rato.';
        case VerifySend.alreadyVerified:
          await _safeCheck();
      }
      _startCooldown();
    } catch (_) {
      error = true;
      note = 'No se pudo mandar el correo. Revisa tu internet e inténtalo otra vez.';
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _note = note;
      _noteIsError = error;
    });
  }

  void _startCooldown() {
    _canSendAt = DateTime.now().add(cooldown);
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() {});
      if (DateTime.now().isAfter(_canSendAt!)) t.cancel();
    });
  }

  int get _secondsLeft {
    final at = _canSendAt;
    if (at == null) return 0;
    final s = at.difference(DateTime.now()).inSeconds;
    return s < 0 ? 0 : s + 1;
  }

  Future<void> _whatsApp() async {
    final ok = await launchUrl(whatsAppUrl(widget.helpPhone, verifyHelpText(widget.email)),
            mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('No se pudo abrir WhatsApp.')));
    }
  }

  Future<void> _otherEmail() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Escribiste mal tu correo?'),
        content:
            Text('Borramos esta cuenta (${widget.email}) y vuelves a crear tu cuenta con el correo bueno. '
                'Tendrás que escribir tus datos otra vez.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, usar otro correo')),
        ],
      ),
    );
    if (ok == true && mounted) await deleteAccountAndLeave(context);
  }

  @override
  Widget build(BuildContext context) {
    if (_firstCheck) {
      return const Scaffold(backgroundColor: Pan.crema, body: Center(child: FloatingBear(size: 112)));
    }
    final theme = Theme.of(context);
    final wait = _secondsLeft;
    return _GateScaffold(
      children: [
        const Center(child: FloatingBear(size: 120)),
        const SizedBox(height: 18),
        FadeSlideIn(
          index: 1,
          child: Text('Confirma tu correo',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium!.copyWith(color: Pan.tostado)),
        ),
        const SizedBox(height: 8),
        FadeSlideIn(
          index: 2,
          child: Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Te mandamos un correo a\n'),
              TextSpan(
                  text: widget.email, style: const TextStyle(fontWeight: FontWeight.w800, color: Pan.cacao)),
              const TextSpan(text: '\nÁbrelo, toca '),
              const TextSpan(text: 'Confirmar mi correo', style: TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(text: ' y regresa aquí.'),
            ]),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge!.copyWith(color: Pan.canela, height: 1.45),
          ),
        ),
        const SizedBox(height: 18),
        FadeSlideIn(
          index: 3,
          child: PanCard(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HoneyButton(
                  label: 'Ya lo confirmé',
                  icon: Icons.check_circle_rounded,
                  busy: _checking && !_firstCheck,
                  onPressed: _confirmPressed,
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    icon: _sending
                        ? const SizedBox(
                            width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.forward_to_inbox_rounded),
                    label: Text(wait > 0
                        ? 'Mandar otra vez en ${wait ~/ 60}:${(wait % 60).toString().padLeft(2, '0')}'
                        : 'Mandar el correo otra vez'),
                    onPressed: _sending || wait > 0 ? null : () => _send(),
                  ),
                ),
                if (_note != null) ...[
                  const SizedBox(height: 12),
                  FadeSlideIn(
                    key: ValueKey(_note),
                    offset: 8,
                    child: Text(
                      _note!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium!.copyWith(
                        color: _noteIsError ? theme.colorScheme.error : Pan.salvia,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  '¿No lo ves? Búscalo en Spam o Promociones. Así cuidamos la panadería de cuentas falsas 🐻',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall!.copyWith(color: Pan.canela),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        FadeSlideIn(
          index: 4,
          child: Column(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.chat_rounded, size: 20),
                label: const Text('¿No te llega? Escríbenos por WhatsApp'),
                onPressed: _whatsApp,
              ),
              TextButton(
                onPressed: _otherEmail,
                child: const Text('Escribí mal mi correo'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// "Esta cuenta está bloqueada": el dueño la bloqueó.
class BlockedPage extends StatelessWidget {
  /// WhatsApp de la panadería, por si fue un error.
  final String helpPhone;
  const BlockedPage({super.key, required this.helpPhone});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _GateScaffold(
      children: [
        Center(
          child: Container(
            width: 104,
            height: 104,
            decoration: const BoxDecoration(color: Color(0xFFF8E1DC), shape: BoxShape.circle),
            child: const Icon(Icons.block_rounded, size: 56, color: Pan.terracota),
          ),
        ),
        const SizedBox(height: 20),
        Text('Esta cuenta está bloqueada',
            textAlign: TextAlign.center, style: theme.textTheme.headlineMedium!.copyWith(color: Pan.tostado)),
        const SizedBox(height: 10),
        Text(
          'Ya no puede hacer pedidos ni mandar mensajes en Panaderoso.\n'
          'Si crees que es un error, escríbenos por WhatsApp.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge!.copyWith(color: Pan.canela, height: 1.45),
        ),
        const SizedBox(height: 24),
        PanCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 48,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.chat_rounded),
                  label: const Text('Escribir por WhatsApp'),
                  onPressed: () => launchUrl(
                    whatsAppUrl(helpPhone, '¡Hola! Me sale que mi cuenta de Panaderoso está bloqueada.'),
                    mode: LaunchMode.externalApplication,
                  ).catchError((_) => false),
                ),
              ),
              const SizedBox(height: 10),
              HoneyButton(
                  label: 'Cerrar sesión', icon: Icons.logout_rounded, onPressed: signOutAndForgetPush),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('¿Borrar tu cuenta?'),
                  content: const Text('Se borran para siempre tu cuenta y tus datos.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
                      child: const Text('Sí, borrar'),
                    ),
                  ],
                ),
              );
              if (ok == true && context.mounted) await deleteAccountAndLeave(context);
            },
            child: const Text('Borrar mi cuenta'),
          ),
        ),
      ],
    );
  }
}

/// Borra la cuenta (función borrarCuenta) y cierra la sesión. Si no se puede, lo dice.
Future<void> deleteAccountAndLeave(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await Repo.instance.deleteMyAccount();
    await signOutAndForgetPush();
  } on RejectedByServer catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (_) {
    messenger
        .showSnackBar(const SnackBar(content: Text('No se pudo. Revisa tu internet e intenta otra vez.')));
  }
}

/// Fondo de miel y contenido centrado (como la pantalla de entrar).
class _GateScaffold extends StatelessWidget {
  final List<Widget> children;
  const _GateScaffold({required this.children});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: WarmBackdrop()),
          SafeArea(
            bottom: false,
            child: ReadableList(
              padding: EdgeInsets.fromLTRB(24, 28, 24, 24 + bottom),
              maxWidth: 480,
              builder: (context, pad) => ListView(padding: pad, children: children),
            ),
          ),
        ],
      ),
    );
  }
}
