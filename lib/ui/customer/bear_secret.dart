import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/bear_jokes.dart';
import '../../logic/shake.dart';
import '../../services/device.dart';
import '../../services/iphone_shake.dart';
import '../../services/shake_sensor.dart';
import '../theme.dart';
import '../widgets.dart';

/// El secreto del oso (solo clientes): si agitas el celular en el menú, o tocas
/// 7 veces seguidas "Panaderoso" arriba, la pantalla tiembla tantito y el oso
/// sale de abajo con un chiste de pan. La primera vez dice "¡Encontraste el
/// secreto del oso!". Se cierra solo o con un toque; tocar al oso cuenta otro.
class BearSecret extends StatefulWidget {
  final Widget child;

  /// false en las pruebas: no prende el sensor de movimiento.
  final bool useSensor;
  const BearSecret({super.key, required this.child, this.useSensor = true});

  @override
  State<BearSecret> createState() => BearSecretState();
}

class BearSecretState extends State<BearSecret> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// Toques seguidos en "Panaderoso" para que salga el oso.
  static const tapsNeeded = 7;
  static const _tapGap = Duration(milliseconds: 800);

  /// Los chistes no se repiten hasta que salgan todos (mientras la app siga abierta).
  static final _deck = JokeDeck();

  final _detector = ShakeDetector();
  late final _tremble = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  Timer? _startTimer;
  int _taps = 0;

  /// Si pasa [_tapGap] sin otro toque, la cuenta vuelve a empezar.
  Timer? _tapTimer;

  /// Un ratito después de cerrar, agitar no lo vuelve a sacar.
  Timer? _quiet;
  bool _found = false;
  ({BearJoke joke, bool first})? _showing;

  bool get _sensor => widget.useSensor && ShakeSensor.supported;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BearMemory.read('secreto').then((v) {
      if (v == '1') _found = true;
    });
    // Un momentito después de abrir, para no estorbar mientras carga el menú.
    if (_sensor) _startTimer = Timer(const Duration(milliseconds: 1500), _listen);
    if (widget.useSensor && isIphoneApp) IphoneShake.listen(reveal);
  }

  Future<void> _listen() async {
    if (!mounted || !_sensor) return;
    _detector.reset();
    await ShakeSensor.start(_onSample);
    if (!mounted) ShakeSensor.stop(_onSample);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_startTimer?.isActive != true) _listen();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Fuera de la app el sensor se apaga (no gasta pila).
      ShakeSensor.stop(_onSample);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _startTimer?.cancel();
    _tapTimer?.cancel();
    _quiet?.cancel();
    ShakeSensor.stop(_onSample);
    IphoneShake.stop(reveal);
    _tremble.dispose();
    super.dispose();
  }

  void _onSample(double x, double y, double z, int ms) {
    if (_detector.add(x, y, z, ms)) reveal();
  }

  /// Un toque en "Panaderoso". Al 7.º seguido, sale el oso.
  void tap() {
    _taps++;
    _tapTimer?.cancel();
    _tapTimer = Timer(_tapGap, () => _taps = 0);
    if (_taps >= tapsNeeded) {
      _tapTimer?.cancel();
      _taps = 0;
      reveal(fromTaps: true);
    }
  }

  /// Saca al oso con un chiste (si no hay otra pantalla o un menú encima).
  void reveal({bool fromTaps = false}) {
    if (!mounted || _showing != null) return;
    if (!fromTaps && _quiet?.isActive == true) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    final first = !_found;
    if (first) {
      _found = true;
      BearMemory.write('secreto', '1');
    }
    setState(() => _showing = (joke: _deck.next(), first: first));
    ShakeSensor.buzz();
    if (!Motion.off(context)) _tremble.forward(from: 0);
  }

  void _closed() {
    if (!mounted) return;
    // Un ratito sin agitar, para que no salga otra vez luego luego.
    _quiet = Timer(const Duration(seconds: 2), () {});
    _detector.reset();
    setState(() => _showing = null);
  }

  @override
  Widget build(BuildContext context) {
    final showing = _showing;
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _tremble,
          child: widget.child,
          builder: (context, child) {
            final t = _tremble.value;
            if (t == 0 || t == 1) return child!;
            // La pantalla tiembla tantito, cada vez menos.
            final dx = math.sin(t * math.pi * 8) * 7 * (1 - t);
            return Transform.translate(offset: Offset(dx, 0), child: child);
          },
        ),
        if (showing != null)
          BearJokePopup(
            key: ObjectKey(showing),
            joke: showing.joke,
            first: showing.first,
            nextJoke: _deck.next,
            onClosed: _closed,
          ),
      ],
    );
  }
}

/// El oso que sale de abajo con su globito y el chiste.
class BearJokePopup extends StatefulWidget {
  final BearJoke joke;

  /// La primera vez: "¡Encontraste el secreto del oso!".
  final bool first;

  /// Otro chiste (al tocar al oso).
  final BearJoke Function() nextJoke;
  final VoidCallback onClosed;
  const BearJokePopup({
    super.key,
    required this.joke,
    required this.nextJoke,
    required this.onClosed,
    this.first = false,
  });

  /// Cuánto espera el remate después de la pregunta.
  static const punchDelay = Duration(milliseconds: 1400);

  /// Cuánto se queda el oso después del remate, si nadie lo toca.
  static Duration stay({required bool first}) => Duration(milliseconds: first ? 7000 : 5500);

  @override
  State<BearJokePopup> createState() => _BearJokePopupState();
}

class _BearJokePopupState extends State<BearJokePopup> with TickerProviderStateMixin {
  late final _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 760));
  late final _bob = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  late final _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  late BearJoke _joke = widget.joke;
  bool _punch = false;
  bool _closing = false;
  Timer? _punchTimer;
  Timer? _closeTimer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final off = Motion.off(context);
    _in.duration = off ? Duration.zero : const Duration(milliseconds: 760);
    _in.reverseDuration = off ? Duration.zero : const Duration(milliseconds: 360);
    if (off) {
      _bob.stop();
    } else if (!_bob.isAnimating) {
      _bob.repeat();
    }
    if (!_started) {
      _started = true;
      _in.forward();
      _schedule();
    }
  }

  void _schedule() {
    _punchTimer?.cancel();
    _closeTimer?.cancel();
    _punchTimer = Timer(BearJokePopup.punchDelay, () {
      if (!mounted) return;
      setState(() => _punch = true);
      _closeTimer = Timer(BearJokePopup.stay(first: widget.first), _close);
    });
  }

  void _another() {
    if (_closing) return;
    HapticFeedback.selectionClick();
    if (!Motion.off(context)) _hop.forward(from: 0);
    setState(() {
      _joke = widget.nextJoke();
      _punch = false;
    });
    _schedule();
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    _punchTimer?.cancel();
    _closeTimer?.cancel();
    _in.reverse().whenComplete(() {
      if (mounted) widget.onClosed();
    });
  }

  @override
  void dispose() {
    _punchTimer?.cancel();
    _closeTimer?.cancel();
    _in.dispose();
    _bob.dispose();
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    const bear = 116.0;
    final veil = CurvedAnimation(parent: _in, curve: const Interval(0, 0.45, curve: Curves.easeOut));
    final rise = CurvedAnimation(
      parent: _in,
      curve: const Interval(0, 0.7, curve: Curves.easeOutBack),
      reverseCurve: Curves.easeInCubic,
    );
    final pop = CurvedAnimation(
      parent: _in,
      curve: const Interval(0.4, 1, curve: Curves.easeOutBack),
      reverseCurve: const Interval(0, 0.6, curve: Curves.easeIn),
    );

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Velo: tocar en cualquier lado cierra.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _close,
            child: FadeTransition(
              opacity: veil,
              child: ColoredBox(color: Pan.cacao.withValues(alpha: 0.22)),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottom + 18, left: 20, right: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ScaleTransition(
                    scale: pop,
                    alignment: Alignment.bottomCenter,
                    child: FadeTransition(
                      opacity: pop.drive(Tween(begin: 0.0, end: 1.0).chain(CurveTween(curve: Curves.easeOut))),
                      child: GestureDetector(
                        onTap: _close,
                        child: _Bubble(joke: _joke, first: widget.first, punch: _punch),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  AnimatedBuilder(
                    animation: Listenable.merge([rise, _bob, _hop]),
                    child: GestureDetector(
                      onTap: _another,
                      child: Semantics(
                        button: true,
                        label: 'Oso de Panaderoso. Toca para otro chiste',
                        child: const BearLogo(size: bear),
                      ),
                    ),
                    builder: (context, child) {
                      // Sube desde abajo de la pantalla, se mece y brinca al tocarlo.
                      final up = (1 - rise.value) * (bear + bottom + 60);
                      final hop = math.sin(_hop.value * math.pi) * 18;
                      final sway = math.sin(_bob.value * 2 * math.pi) * 0.06;
                      return Transform.translate(
                        offset: Offset(0, up - hop),
                        child: Transform.rotate(angle: sway, child: child),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final BearJoke joke;
  final bool first;
  final bool punch;
  const _Bubble({required this.joke, required this.first, required this.punch});

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.medio);
    const line = TextStyle(fontWeight: FontWeight.w800, fontSize: 17.5, height: 1.25, color: Pan.cacao);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 340),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            decoration: BoxDecoration(
              color: Pan.papel,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Pan.mielClara, width: 2),
              boxShadow: const [BoxShadow(color: Color(0x403B2A1E), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: Semantics(
              liveRegion: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (first) ...[
                    const Text(
                      '¡Encontraste el secreto del oso! 🎉',
                      style: TextStyle(
                        fontFamily: 'Fraunces',
                        fontWeight: FontWeight.w700,
                        fontSize: 17.5,
                        height: 1.2,
                        color: Pan.caramelo,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  AnimatedSwitcher(
                    duration: d,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.topLeft,
                      children: [...previous, ?current],
                    ),
                    child: Column(
                      key: ObjectKey(joke),
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(joke.setup, style: line),
                        const SizedBox(height: 8),
                        // El remate ocupa su lugar desde el principio (el globo no brinca).
                        AnimatedSlide(
                          offset: punch ? Offset.zero : const Offset(0, 0.25),
                          duration: d,
                          curve: Motion.rebote,
                          child: AnimatedOpacity(
                            opacity: punch ? 1 : 0,
                            duration: d,
                            child: Text(joke.punch, style: line.copyWith(color: Pan.caramelo)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedOpacity(
                    opacity: punch ? 1 : 0,
                    duration: d,
                    child: const Text(
                      'Toca al oso para otro chiste',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Pan.canela),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // La colita del globo, apuntando al oso.
          const CustomPaint(size: Size(26, 12), painter: _TailPainter()),
        ],
      ),
    );
  }
}

class _TailPainter extends CustomPainter {
  const _TailPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, -2)
      ..lineTo(size.width, -2)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = Pan.papel);
    final edge = Paint()
      ..color = Pan.mielClara
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawLine(const Offset(0, 0), Offset(size.width / 2, size.height), edge);
    canvas.drawLine(Offset(size.width, 0), Offset(size.width / 2, size.height), edge);
  }

  @override
  bool shouldRepaint(_TailPainter oldDelegate) => false;
}
