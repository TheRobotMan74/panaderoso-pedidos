import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/flavors.dart';
import '../../logic/market.dart';
import '../../models.dart';
import '../../services/push.dart';
import '../../services/repo.dart';
import '../customer/customer_home.dart' show QtyStepper;
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';
import 'caja_size.dart';

/// La caja del mercadito. Es la pantalla de inicio de la tablet del puesto
/// (cuenta "caja") y el dueño también la puede abrir en su celular.
///
/// El cliente toca su pan (cada toque = una pieza), ve el total y se cobra con
/// un toque. Cada venta se guarda directo en Firestore: si no hay señal, se
/// queda en la tablet y se sube sola cuando vuelve (no hay que esperar a nada).
class MarketPosPage extends StatefulWidget {
  /// true en la tablet del puesto: es su pantalla de inicio (salir = cerrar sesión).
  final bool asCaja;
  const MarketPosPage({super.key, this.asCaja = false});

  @override
  State<MarketPosPage> createState() => _MarketPosPageState();
}

class _MarketPosPageState extends State<MarketPosPage> {
  late final Stream<Market?> _market = Repo.instance.openMarket();
  final _ticket = MarketTicket();

  /// Lo de Ajustes (de aquí salen los datos para transferir). Se escucha una sola vez
  /// para toda la caja y no en cada mercadito: al pasar de uno a otro sin cerrar la app,
  /// Firestore no le repite los datos al que llega y la cuenta dejaba de salir.
  final _config = ValueNotifier<AppConfig?>(null);
  late final StreamSubscription<AppConfig> _configSub;

  String? _salesOf;
  Stream<({List<MarketSale> sales, bool offline})>? _sales;
  String? _lastMarket;

  /// Si la caja está aplicando su tamaño a la pantalla (ver CajaSize).
  bool _sized = false;

  @override
  void initState() {
    super.initState();
    _configSub = Repo.instance
        .config()
        .listen((c) => _config.value = c, onError: (Object e) => debugPrint('Datos para transferir: $e'));
    // En la tablet la caja usa toda la pantalla (sin marco ni barras de Android).
    WideFrame.useFullWidth(true);
    // Y del tamaño que se escogió en este aparato (⋮ → Tamaño de la pantalla).
    CajaSize.hold();
    _sized = true;
    if (widget.asCaja) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky).catchError((_) {});
    }
  }

  /// Al salir de la caja el panel regresa a su tamaño normal desde que empieza
  /// la animación, no hasta que termina.
  void _releaseSize() {
    if (!_sized) return;
    _sized = false;
    CajaSize.release();
  }

  @override
  void dispose() {
    _releaseSize();
    WideFrame.useFullWidth(false);
    if (widget.asCaja) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).catchError((_) {});
    }
    _configSub.cancel();
    _config.dispose();
    _ticket.dispose();
    super.dispose();
  }

  Stream<({List<MarketSale> sales, bool offline})> _salesFor(String marketId) {
    if (_salesOf != marketId || _sales == null) {
      _salesOf = marketId;
      _sales = Repo.instance.marketSales(marketId);
    }
    return _sales!;
  }

  String _sell(Market m, List<OrderItem> items, double total, MarketPay pay, double? received) {
    final repo = Repo.instance;
    final id = repo.newMarketSaleId();
    // Sin await: sin señal, la venta se queda en la tablet y se sube sola después.
    unawaited(repo
        .saveMarketSale(id: id, market: m, items: items, total: total, pay: pay, received: received)
        .catchError((Object e) => _toast('Una venta no se pudo guardar: $e')));
    return id;
  }

  void _undo(String saleId) {
    unawaited(Repo.instance.setMarketSaleCancelled(saleId, true).catchError((Object e) {
      _toast('No se pudo cancelar la venta: $e');
    }));
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _exit() async {
    if (!widget.asCaja) {
      Navigator.of(context).maybePop();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cerrar sesión de la tablet?'),
        content: const Text('Para volver a vender, hay que entrar otra vez con la cuenta del mercadito.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, cerrar')),
        ],
      ),
    );
    if (ok == true) await signOutAndForgetPush();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Market?>(
      stream: _market,
      builder: (context, snap) {
        final Widget page;
        if (snap.hasError) {
          page = _NoMarket(
            key: const ValueKey('error'),
            asCaja: widget.asCaja,
            onExit: _exit,
            title: 'Esta cuenta no puede abrir la caja',
            message: 'Pídele al dueño que la ponga como cuenta de la tablet (Mercadito → Tablet del puesto).',
          );
        } else if (!snap.hasData && snap.connectionState == ConnectionState.waiting) {
          page = const Scaffold(
            key: ValueKey('cargando'),
            backgroundColor: Pan.crema,
            body: Center(child: FloatingBear(size: 112)),
          );
        } else if (snap.data == null) {
          page = _NoMarket(key: const ValueKey('cerrado'), asCaja: widget.asCaja, onExit: _exit);
        } else {
          final m = snap.data!;
          // Mercadito nuevo: la cuenta empieza vacía.
          if (_lastMarket != null && _lastMarket != m.id) {
            WidgetsBinding.instance.addPostFrameCallback((_) => _ticket.clear());
          }
          _lastMarket = m.id;
          page = StreamBuilder<({List<MarketSale> sales, bool offline})>(
            key: ValueKey(m.id),
            stream: _salesFor(m.id),
            builder: (context, sales) => MarketPosView(
              market: m,
              sales: sales.data?.sales ?? const [],
              offline: sales.data?.offline ?? false,
              config: _config,
              ticket: _ticket,
              asCaja: widget.asCaja,
              onSell: (items, total, pay, received) => _sell(m, items, total, pay, received),
              onUndo: _undo,
              onExit: _exit,
            ),
          );
        }
        return PopScope(
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) _releaseSize();
          },
          child: FadeThroughSwitcher(child: page),
        );
      },
    );
  }
}

typedef SellFn = String Function(List<OrderItem> items, double total, MarketPay pay, double? received);

/// La pantalla de venta, sin Firebase (se puede probar sola).
class MarketPosView extends StatefulWidget {
  final Market market;
  final List<MarketSale> sales;
  final bool offline;

  /// Lo de Ajustes, en vivo (null = todavía no llega).
  final ValueListenable<AppConfig?>? config;
  final MarketTicket ticket;
  final bool asCaja;

  /// Guarda la venta y regresa su id (para poder deshacerla).
  final SellFn onSell;
  final void Function(String saleId) onUndo;
  final VoidCallback onExit;

  const MarketPosView({
    super.key,
    required this.market,
    required this.sales,
    required this.ticket,
    required this.onSell,
    required this.onUndo,
    required this.onExit,
    this.offline = false,
    this.config,
    this.asCaja = false,
  });

  /// Desde este ancho la cuenta va a la derecha (tablet acostada).
  static const wideFrom = 900.0;

  @override
  State<MarketPosView> createState() => _MarketPosViewState();
}

class _MarketPosViewState extends State<MarketPosView> {
  ({String id, double total, double? change, bool gift})? _thanks;
  Timer? _thanksTimer;
  bool _fitting = false;

  @override
  void dispose() {
    _thanksTimer?.cancel();
    super.dispose();
  }

  List<MarketUnit> get _units => marketUnits(widget.market);

  Future<void> _charge(List<MarketUnit> units) async {
    final t = widget.ticket;
    if (t.isEmpty) return;
    final r = await showMarketPayDialog(context, ticket: t, units: units, config: widget.config);
    if (r == null || !mounted || t.isEmpty) return;
    // Lo regalado (o todo, si se escogió "Regalo") sale de lo que llevas pero no se cobra.
    final total = t.total(units, allGift: r.gift);
    final items = t.toItems(units, allGift: r.gift);
    if (items.isEmpty) return;
    final id = widget.onSell(items, total, r.pay, r.received);
    t.clear();
    HapticFeedback.mediumImpact();
    setState(() => _thanks = (
          id: id,
          total: total,
          change: r.received == null ? null : r.received! - total,
          gift: total == 0,
        ));
    _thanksTimer?.cancel();
    _thanksTimer = Timer(const Duration(milliseconds: 3200), () {
      if (mounted) setState(() => _thanks = null);
    });
  }

  void _undoLast() {
    final th = _thanks;
    if (th == null) return;
    widget.onUndo(th.id);
    _thanksTimer?.cancel();
    setState(() => _thanks = null);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Venta cancelada. Los panes regresan a la lista.')));
  }

  void _openSales() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => MarketSalesSheet(
          sales: widget.sales,
          canRestore: false,
          onCancel: widget.onUndo,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final units = _units;
    final remaining = remainingByUnit(units, widget.sales);
    // Si ya no alcanza lo que hay en la cuenta (alguien más vendió, o el dueño
    // cambió lo que lleva), se ajusta después de dibujar.
    final over = widget.ticket.keys.any((k) => widget.ticket.qtyOf(k) > (remaining[k] ?? 0));
    if (over && !_fitting) {
      _fitting = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _fitting = false;
        if (mounted) widget.ticket.fitTo(remaining);
      });
    }
    final pending = widget.sales.where((s) => s.pending).length;

    return Scaffold(
      backgroundColor: Pan.crema,
      body: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= MarketPosView.wideFrom;
          final header = _PosHeader(
            market: widget.market,
            offline: widget.offline,
            pending: pending,
            asCaja: widget.asCaja,
            onSales: _openSales,
            onSize: () => showCajaSizeSheet(context),
            onExit: widget.onExit,
          );
          final grid = ListenableBuilder(
            listenable: Listenable.merge([widget.ticket, CajaSize.panes]),
            builder: (context, _) => _UnitGrid(
              units: units,
              remaining: remaining,
              ticket: widget.ticket,
              maxTile: wide ? 236 : (c.maxWidth >= 600 ? 250 : 210),
              tileScale: CajaSize.panes.value,
              holdOrder: _thanks != null,
            ),
          );
          final Widget body;
          if (wide) {
            body = Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SafeArea(
                    right: false,
                    child: Column(children: [header, Expanded(child: grid)]),
                  ),
                ),
                SizedBox(
                  width: c.maxWidth >= 1200 ? 400 : 360,
                  child: _TicketPanel(units: units, ticket: widget.ticket, onCharge: () => _charge(units)),
                ),
              ],
            );
          } else {
            body = SafeArea(
              bottom: false,
              child: Column(
                children: [
                  header,
                  Expanded(child: grid),
                  _TicketBar(units: units, ticket: widget.ticket, onCharge: () => _charge(units)),
                ],
              ),
            );
          }
          return Stack(
            children: [
              Positioned.fill(child: body),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: _thanks == null,
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.medio),
                    switchInCurve: Motion.rebote,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(a), child: child),
                    ),
                    child: _thanks == null
                        ? const SizedBox.shrink()
                        : _ThanksOverlay(
                            key: ValueKey(_thanks!.id),
                            total: _thanks!.total,
                            change: _thanks!.change,
                            gift: _thanks!.gift,
                            onClose: () => setState(() => _thanks = null),
                            onUndo: _undoLast,
                          ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Arriba: el oso, el lugar y si hay señal
// ---------------------------------------------------------------------------

class _PosHeader extends StatelessWidget {
  final Market market;
  final bool offline;
  final int pending;
  final bool asCaja;
  final VoidCallback onSales;
  final VoidCallback onSize;
  final VoidCallback onExit;
  const _PosHeader({
    required this.market,
    required this.offline,
    required this.pending,
    required this.asCaja,
    required this.onSales,
    required this.onSize,
    required this.onExit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: EdgeInsets.fromLTRB(phone ? 16 : 28, phone ? 10 : 18, phone ? 8 : 16, 4),
      child: Row(
        children: [
          BearLogo(size: phone ? 42 : 56),
          SizedBox(width: phone ? 10 : 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '¿Qué se te antoja?',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (phone ? theme.textTheme.headlineSmall : theme.textTheme.headlineMedium)!
                      .copyWith(height: 1.1),
                ),
                const SizedBox(height: 2),
                Text(
                  'Toca tu pan para agregarlo · ${market.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(color: Pan.canela, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SyncPill(offline: offline, pending: pending, compact: phone),
          PopupMenuButton<String>(
            tooltip: 'Más',
            icon: const Icon(Icons.more_vert_rounded, color: Pan.canela),
            onSelected: (v) => switch (v) {
              'ventas' => onSales(),
              'tamano' => onSize(),
              _ => onExit(),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'ventas',
                child: ListTile(leading: Icon(Icons.receipt_long_rounded), title: Text('Ventas de hoy')),
              ),
              const PopupMenuItem(
                value: 'tamano',
                child: ListTile(
                  leading: Icon(Icons.zoom_out_map_rounded),
                  title: Text('Tamaño de la pantalla'),
                ),
              ),
              PopupMenuItem(
                value: 'salir',
                child: ListTile(
                  leading: Icon(asCaja ? Icons.logout_rounded : Icons.arrow_back_rounded),
                  title: Text(asCaja ? 'Cerrar sesión' : 'Volver al panel'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "En línea" / "Sin señal" / "3 por subir": las ventas nunca se pierden,
/// pero así sabes si ya llegaron.
class SyncPill extends StatelessWidget {
  final bool offline;
  final int pending;
  final bool compact;
  const SyncPill({super.key, required this.offline, required this.pending, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final (Widget icon, String text, Color bg, Color fg, String tip) = pending > 0
        ? (
            const Icon(Icons.upload_rounded, size: 17, color: Pan.tostado),
            compact ? '$pending' : '$pending por subir',
            Pan.mielClara,
            Pan.tostado,
            'Ventas guardadas en este aparato que se suben solas en cuanto haya señal.',
          )
        : offline
            ? (
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(color: Pan.canela, shape: BoxShape.circle),
                ),
                compact ? '' : 'Sin señal',
                Pan.harina,
                Pan.tostado,
                'Sin internet: puedes seguir vendiendo, todo se guarda y se sube después.',
              )
            : (
                const PulseDot(size: 7),
                compact ? '' : 'En línea',
                Pan.salviaClara,
                const Color(0xFF2E4B24),
                'Conectado: las ventas ya están guardadas.',
              );
    return Tooltip(
      message: tip,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.medio),
        padding: EdgeInsets.fromLTRB(text.isEmpty ? 6 : 8, 4, text.isEmpty ? 6 : 12, 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 22, child: Center(child: icon)),
            if (text.isNotEmpty) ...[
              const SizedBox(width: 5),
              Text(text, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: fg)),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Los panes
// ---------------------------------------------------------------------------

class _UnitGrid extends StatefulWidget {
  final List<MarketUnit> units;
  final Map<String, int> remaining;
  final MarketTicket ticket;
  final double maxTile;

  /// Tamaño de los panes que se escogió (1 = normal, 0.8 = al 80 %).
  final double tileScale;

  /// Mientras sale el "¡Gracias!" (que tapa los panes) no se mueve nada: el pan
  /// que se acabó se va al fondo cuando ya se ve, para que se note.
  final bool holdOrder;
  const _UnitGrid({
    required this.units,
    required this.remaining,
    required this.ticket,
    required this.maxTile,
    this.tileScale = 1,
    this.holdOrder = false,
  });

  /// Lo que tarda un pan en irse al fondo (o en subir si vuelve a haber).
  static const move = Duration(milliseconds: 700);

  /// Después de que se quita el "¡Gracias!", para que ya no estorbe.
  static const afterThanks = Duration(milliseconds: 280);

  @override
  State<_UnitGrid> createState() => _UnitGridState();
}

class _UnitGridState extends State<_UnitGrid> {
  /// El orden en que se ven los panes ahorita (por su clave).
  late List<String> _order = _wanted();
  Timer? _later;

  List<String> _wanted() => [for (final u in soldOutLast(widget.units, widget.remaining)) u.key];

  /// El orden que ya se ve, sin los panes que ya no están y con los nuevos al final.
  List<String> _kept(List<String> wanted) {
    final there = wanted.toSet();
    final kept = [
      for (final k in _order)
        if (there.contains(k)) k
    ];
    final seen = kept.toSet();
    return [
      ...kept,
      for (final k in wanted)
        if (!seen.contains(k)) k
    ];
  }

  static bool _same(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void didUpdateWidget(_UnitGrid old) {
    super.didUpdateWidget(old);
    final wanted = _wanted();
    if (_same(wanted, _order)) {
      _later?.cancel();
      _later = null;
      return;
    }
    if (widget.holdOrder || _later != null || old.holdOrder) {
      _order = _kept(wanted);
      if (widget.holdOrder) {
        _later?.cancel();
        _later = null;
      } else {
        _later ??= Timer(_UnitGrid.afterThanks, () {
          _later = null;
          if (mounted) setState(() => _order = _wanted());
        });
      }
      return;
    }
    _order = wanted;
  }

  @override
  void dispose() {
    _later?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width < 600;
    if (widget.units.isEmpty) {
      return const EmptyState(
        title: 'No hay panes en el mercadito',
        message: 'Agrégalos en tu panel: Mercadito → Cambiar panes.',
      );
    }
    final byKey = {for (final u in widget.units) u.key: u};
    final f = widget.tileScale.clamp(0.4, 2.0);
    final gap = (phone ? 12 : 18) * f.clamp(0.7, 1.0);
    final side = phone ? 12.0 : 24.0;
    final ticket = widget.ticket;
    final remaining = widget.remaining;
    final place = {for (var i = 0; i < _order.length; i++) _order[i]: i};
    bool out(String k) => (remaining[k] ?? 0) <= 0;

    Widget tile(String k, double w, double h) {
      final u = byKey[k]!;
      final inTicket = ticket.qtyOf(k);
      final left = (remaining[k] ?? 0) - inTicket;
      return FadeSlideIn(
        index: place[k]!,
        // El pan se arma a su tamaño de siempre y se dibuja más chico o más
        // grande: así las letras y los botoncitos crecen o se encogen con él.
        child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: w / f,
            height: h / f,
            child: UnitTile(
              unit: u,
              inTicket: inTicket,
              left: left,
              onAdd: left > 0 ? () => ticket.add(k, left: remaining[k] ?? 0) : null,
              onRemove: inTicket > 0 ? () => ticket.remove(k) : null,
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, c) {
        // Las mismas cuentas que una cuadrícula normal: cuántos caben por
        // renglón sin pasarse del tamaño de cada pan.
        final width = math.max(0.0, c.maxWidth - side * 2);
        final cols = math.max(1, (width / (widget.maxTile * f + gap)).ceil());
        final w = math.max(0.0, width - gap * (cols - 1)) / cols;
        final h = w / 0.8;
        final rows = (_order.length / cols).ceil();
        // Los agotados se dibujan abajo: los que suben pasan por encima.
        final paint = [
          for (final k in _order)
            if (out(k)) k,
          for (final k in _order)
            if (!out(k)) k,
        ];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(side, 12, side, 24),
          child: SizedBox(
            width: width,
            height: rows * h + math.max(0, rows - 1) * gap,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final k in paint)
                  _GridSlot(
                    key: ValueKey(k),
                    index: place[k]!,
                    cols: cols,
                    width: w,
                    height: h,
                    gap: gap,
                    sinking: out(k),
                    animate: !Motion.off(context),
                    child: tile(k, w, h),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// El lugar de un pan en la cuadrícula. Si le toca otro lugar (porque se acabó
/// o porque volvió a haber), se desliza hasta allá en vez de brincar.
class _GridSlot extends StatefulWidget {
  final int index;
  final int cols;
  final double width;
  final double height;
  final double gap;

  /// Se va al fondo (agotado): se encoge un poquito en el camino. Los demás
  /// "flotan": crecen tantito mientras suben.
  final bool sinking;

  /// false si el teléfono tiene las animaciones apagadas: se acomoda de una vez.
  final bool animate;
  final Widget child;
  const _GridSlot({
    super.key,
    required this.index,
    required this.cols,
    required this.width,
    required this.height,
    required this.gap,
    required this.sinking,
    required this.animate,
    required this.child,
  });

  @override
  State<_GridSlot> createState() => _GridSlotState();
}

class _GridSlotState extends State<_GridSlot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: _UnitGrid.move, value: 1);

  /// Columna y renglón (pueden ir a medias mientras se mueve).
  late Offset _from = _cell(widget.index, widget.cols);
  late Offset _to = _from;

  static Offset _cell(int i, int cols) => Offset((i % cols).toDouble(), (i ~/ cols).toDouble());

  Offset get _now => Offset.lerp(_from, _to, Curves.easeInOutCubic.transform(_c.value))!;

  @override
  void didUpdateWidget(_GridSlot old) {
    super.didUpdateWidget(old);
    final to = _cell(widget.index, widget.cols);
    if (to == _to) return;
    // Si cambió cuántos caben por renglón (girar la tablet, cambiar el tamaño)
    // se acomoda de una vez: solo se anima cuando un pan cambia de lugar.
    if (old.cols != widget.cols || !widget.animate) {
      _c.value = 1;
      _from = _to = to;
      return;
    }
    _from = _now;
    _to = to;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final p = _now;
          final bump = _c.isAnimating ? math.sin(math.pi * _c.value) : 0.0;
          return Positioned(
            left: p.dx * (widget.width + widget.gap),
            top: p.dy * (widget.height + widget.gap),
            width: widget.width,
            height: widget.height,
            // Siempre el mismo Transform (aunque no se mueva): si se quitara y
            // pusiera, el pan se volvería a armar y "aparecería" otra vez.
            child: Transform.scale(scale: widget.sinking ? 1 - 0.1 * bump : 1 + 0.03 * bump, child: child),
          );
        },
      );
}

/// Un pan (o un sabor) en la caja. Tocarlo = una pieza más.
class UnitTile extends StatelessWidget {
  final MarketUnit unit;

  /// Cuántas lleva en la cuenta.
  final int inTicket;

  /// Cuántas quedan sin contar las de la cuenta.
  final int left;
  final VoidCallback? onAdd;
  final VoidCallback? onRemove;
  const UnitTile({
    super.key,
    required this.unit,
    required this.inTicket,
    required this.left,
    this.onAdd,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final soldOut = left <= 0 && inTicket == 0;
    final selected = inTicket > 0;
    final (String leftText, Color leftColor) = left <= 0
        ? (inTicket > 0 ? 'Ya no hay más' : 'Agotado', Pan.terracota)
        : left <= 3
            ? (left == 1 ? '¡Queda 1!' : '¡Últimas $left!', Pan.terracota)
            : ('Quedan $left', Pan.canela);
    final card = AnimatedContainer(
      duration: Motion.of(context, Motion.rapido),
      curve: Motion.curva,
      decoration: BoxDecoration(
        color: Pan.papel,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: selected ? Pan.miel : const Color(0x00FFFFFF), width: 3),
        boxShadow: selected
            ? const [BoxShadow(color: Color(0x40E8960F), blurRadius: 18, offset: Offset(0, 8))]
            : Pan.sombra,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(borderRadius: BorderRadius.circular(19), child: UnitArt(unit: unit)),
                  if (unit.flavor.isNotEmpty)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(7, 3, 10, 3),
                        decoration: BoxDecoration(
                          color: Pan.papel.withValues(alpha: 0.92),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(flavorEmoji(unit.flavor), style: const TextStyle(fontSize: 14)),
                            const SizedBox(width: 4),
                            Text(unit.flavor,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 13, color: Pan.tostado)),
                          ],
                        ),
                      ),
                    ),
                  if (selected) Positioned(top: 6, right: 6, child: _QtyBadge(qty: inTicket)),
                  if (selected && onRemove != null)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Tooltip(
                        message: 'Quitar uno',
                        child: Pressable(
                          onTap: onRemove,
                          haptic: true,
                          scale: 0.85,
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: const BoxDecoration(
                              color: Pan.papel,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(color: Color(0x267A4A12), blurRadius: 8, offset: Offset(0, 3))
                              ],
                            ),
                            child: const Icon(Icons.remove_rounded, color: Pan.cacao),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Siempre el alto de dos renglones, para que los precios queden parejos.
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(16.5) * 1.15 * 2 + 1,
                  child: Text(
                    unit.item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium!.copyWith(fontSize: 16.5, height: 1.15),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      money(unit.price),
                      style: theme.textTheme.titleLarge!
                          .copyWith(color: Pan.caramelo, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: AnimatedCount(
                        leftText,
                        alignment: Alignment.centerRight,
                        maxLines: 1,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: leftColor),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Semantics(
      button: true,
      label: '${unit.label}, ${money(unit.price)}. $leftText',
      child: Pressable(
        onTap: onAdd == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onAdd!();
              },
        scale: 0.95,
        // Al acabarse se apaga y le cae el sello de "Agotado" (sin brincos).
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            AnimatedOpacity(
              opacity: soldOut ? 0.45 : 1,
              duration: Motion.of(context, Motion.medio),
              curve: Motion.curva,
              child: card,
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.medio),
                    switchInCurve: Motion.rebote,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                    child: !soldOut
                        ? const SizedBox.shrink()
                        : Transform.rotate(
                            key: const ValueKey('agotado'),
                            angle: -0.12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: Pan.terracota,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text('Agotado',
                                  style: TextStyle(
                                      color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// La foto del pan, o su dibujito con los colores del sabor.
class UnitArt extends StatelessWidget {
  final MarketUnit unit;
  const UnitArt({super.key, required this.unit});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          final side = c.biggest.longestSide.isFinite ? c.biggest.longestSide : 160.0;
          final url = unit.item.imageUrl;
          if (url != null && url.isNotEmpty) {
            return FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: ProductImage(url: url, name: unit.item.name, size: side),
            );
          }
          final (emoji, colors) = productArt(unit.item.name);
          return Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.3, -0.4),
                radius: 1.1,
                colors: unit.flavor.isEmpty ? colors : flavorColors(unit.flavor, colors),
              ),
            ),
            alignment: Alignment.center,
            child: Text(emoji, style: TextStyle(fontSize: c.biggest.shortestSide * 0.5, height: 1)),
          );
        },
      );
}

/// Colores del fondo según el sabor (chocolate café, caramelo miel, glaseado rosa…).
List<Color> flavorColors(String flavor, List<Color> fallback) {
  final n = flavor.toLowerCase();
  if (n.contains('chocol') ||
      n.contains('cacao') ||
      n.contains('nutella') ||
      n.contains('café') ||
      n.contains('cafe')) {
    return const [Color(0xFFF6E2D0), Color(0xFFD9A77F)];
  }
  if (n.contains('caramel') || n.contains('cajeta') || n.contains('miel') || n.contains('dulce')) {
    return const [Color(0xFFFFF1CF), Color(0xFFF9D27A)];
  }
  if (n.contains('glase') || n.contains('fresa') || n.contains('rosa')) {
    return const [Color(0xFFFFE6E1), Color(0xFFF5B3A6)];
  }
  if (n.contains('vainilla') || n.contains('crema') || n.contains('coco')) {
    return const [Color(0xFFFFF8E7), Color(0xFFF3DDA8)];
  }
  if (n.contains('limón') || n.contains('limon')) return const [Color(0xFFF6F7D8), Color(0xFFE2E58F)];
  return fallback;
}

/// El numerito de miel de cuántas lleva; brinca cada que cambia.
class _QtyBadge extends StatelessWidget {
  final int qty;
  const _QtyBadge({required this.qty});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        key: ValueKey(qty),
        tween: Tween(begin: Motion.off(context) ? 1 : 1.35, end: 1),
        duration: Motion.of(context, const Duration(milliseconds: 380)),
        curve: Motion.rebote,
        builder: (context, s, child) => Transform.scale(scale: s, child: child),
        child: Container(
          constraints: const BoxConstraints(minWidth: 42),
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            gradient: Pan.gradienteMiel,
            borderRadius: BorderRadius.circular(21),
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: const [BoxShadow(color: Color(0x40E8960F), blurRadius: 10, offset: Offset(0, 4))],
          ),
          alignment: Alignment.center,
          child: Text('$qty',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Pan.cacao)),
        ),
      );
}

// ---------------------------------------------------------------------------
// La cuenta
// ---------------------------------------------------------------------------

/// A la derecha en la tablet acostada: lo que lleva, el total y "Cobrar".
class _TicketPanel extends StatelessWidget {
  final List<MarketUnit> units;
  final MarketTicket ticket;
  final VoidCallback onCharge;
  const _TicketPanel({required this.units, required this.ticket, required this.onCharge});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Pan.papel,
        borderRadius: BorderRadius.horizontal(left: Radius.circular(32)),
        boxShadow: [BoxShadow(color: Color(0x1F7A4A12), blurRadius: 30, offset: Offset(-4, 0))],
      ),
      child: SafeArea(
        left: false,
        child: ListenableBuilder(
          listenable: ticket,
          builder: (context, _) => _TicketBody(units: units, ticket: ticket, onCharge: onCharge),
        ),
      ),
    );
  }
}

class _TicketBody extends StatelessWidget {
  final List<MarketUnit> units;
  final MarketTicket ticket;
  final VoidCallback onCharge;

  /// En la hoja de abajo (celular): sin el área que se estira.
  final bool inSheet;
  const _TicketBody(
      {required this.units, required this.ticket, required this.onCharge, this.inSheet = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = ticket.ticketLines(units);
    final total = ticket.total(units);
    final listTotal = ticket.listTotal(units);
    final gifts = ticket.gifts;
    final pieces = ticket.pieces;
    final list = lines.isEmpty
        ? Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Opacity(opacity: 0.85, child: FloatingBear(size: 84)),
                  const SizedBox(height: 14),
                  Text('Toca un pan para empezar', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text('Cada toque es una pieza.', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          )
        : ListView.separated(
            shrinkWrap: inSheet,
            padding: const EdgeInsets.symmetric(vertical: 6),
            itemCount: lines.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 64),
            itemBuilder: (context, i) => _TicketLine(
              line: lines[i],
              onAdd: () => ticket.add(lines[i].unit.key, left: 1 << 30),
              onRemove: () => ticket.remove(lines[i].unit.key),
            ),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      child: Column(
        mainAxisSize: inSheet ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Tu cuenta', style: theme.textTheme.headlineSmall)),
              AnimatedOpacity(
                opacity: lines.isEmpty ? 0 : 1,
                duration: Motion.of(context, Motion.rapido),
                child: TextButton.icon(
                  onPressed: lines.isEmpty ? null : ticket.clear,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('Borrar'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (inSheet) Flexible(child: list) else Expanded(child: list),
          const Divider(height: 22),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total', style: theme.textTheme.titleMedium!.copyWith(color: Pan.canela)),
                    AnimatedCount(
                      pieces == 0
                          ? 'Sin panes'
                          : '$pieces ${pieces == 1 ? 'pieza' : 'piezas'}'
                              '${gifts > 0 ? ' · 🎁 $gifts de regalo' : ''}',
                      alignment: Alignment.centerLeft,
                      style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (listTotal != total)
                    Text(
                      money(listTotal),
                      style: theme.textTheme.bodyMedium!.copyWith(
                        color: Pan.canela,
                        decoration: TextDecoration.lineThrough,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  AnimatedCount(
                    money(total),
                    alignment: Alignment.centerRight,
                    style: theme.textTheme.displaySmall!.copyWith(color: Pan.caramelo, fontSize: 44),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          HoneyButton(
            label: lines.isEmpty ? 'Cobrar' : 'Cobrar ${money(total)}',
            icon: Icons.payments_rounded,
            onPressed: lines.isEmpty ? null : onCharge,
          ),
        ],
      ),
    );
  }
}

class _TicketLine extends StatelessWidget {
  final TicketLine line;
  final VoidCallback onAdd;
  final VoidCallback onRemove;
  const _TicketLine({required this.line, required this.onAdd, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final unit = line.unit;
    final emoji = unit.flavor.isEmpty ? productArt(unit.item.name).$1 : flavorEmoji(unit.flavor);
    final small = theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: Pan.crema, borderRadius: BorderRadius.circular(14)),
            child: Text(emoji, style: const TextStyle(fontSize: 24)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(unit.item.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: [
                      if (unit.flavor.isNotEmpty) unit.flavor,
                      if (line.gifts > 0) line.paid == 0 ? '🎁 De regalo' : '🎁 ${line.gifts} de regalo',
                      if (line.specialPrice) '${money(line.price)} c/u',
                      '',
                    ].join(' · ')),
                    if (line.special)
                      TextSpan(
                        text: money(line.listTotal),
                        style: const TextStyle(decoration: TextDecoration.lineThrough, color: Pan.canela),
                      ),
                    if (line.special) const TextSpan(text: ' '),
                    TextSpan(text: money(line.total)),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
              ],
            ),
          ),
          QtyStepper(qty: line.qty, size: 36, onAdd: onAdd, onRemove: onRemove),
        ],
      ),
    );
  }
}

/// Abajo en el celular o la tablet parada: total y "Cobrar". Se toca para ver la cuenta.
class _TicketBar extends StatelessWidget {
  final List<MarketUnit> units;
  final MarketTicket ticket;
  final VoidCallback onCharge;
  const _TicketBar({required this.units, required this.ticket, required this.onCharge});

  void _open(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
            child: ListenableBuilder(
              listenable: ticket,
              builder: (context, _) => _TicketBody(
                units: units,
                ticket: ticket,
                inSheet: true,
                onCharge: () {
                  Navigator.pop(ctx);
                  onCharge();
                },
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: const BoxDecoration(
        color: Pan.papel,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x1F7A4A12), blurRadius: 24, offset: Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 14, 12),
          child: ListenableBuilder(
            listenable: ticket,
            builder: (context, _) {
              final pieces = ticket.pieces;
              final total = ticket.total(units);
              return Row(
                children: [
                  Expanded(
                    child: Pressable(
                      onTap: pieces == 0 ? null : () => _open(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: AnimatedCount(
                                  pieces == 0
                                      ? 'Toca un pan para empezar'
                                      : 'Tu cuenta · $pieces ${pieces == 1 ? 'pieza' : 'piezas'}',
                                  alignment: Alignment.centerLeft,
                                  maxLines: 1,
                                  style: theme.textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              if (pieces > 0)
                                const RotatedBox(
                                  quarterTurns: 2,
                                  child: Icon(Icons.expand_more_rounded, size: 18, color: Pan.canela),
                                ),
                            ],
                          ),
                          AnimatedCount(
                            money(total),
                            alignment: Alignment.centerLeft,
                            style: theme.textTheme.headlineMedium!.copyWith(color: Pan.caramelo),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: HoneyButton(
                      label: 'Cobrar',
                      icon: Icons.payments_rounded,
                      onPressed: pieces == 0 ? null : onCharge,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Cobrar
// ---------------------------------------------------------------------------

/// Cómo pagó y con cuánto (efectivo), o si fue regalo. Null = se regresó sin cobrar.
///
/// Desde aquí también se regalan piezas o se cobran a otro precio (cambia la
/// cuenta [ticket], así que el total se ve al momento).
Future<({MarketPay pay, double? received, bool gift})?> showMarketPayDialog(
  BuildContext context, {
  required MarketTicket ticket,
  required List<MarketUnit> units,
  ValueListenable<AppConfig?>? config,
}) =>
    showDialog<({MarketPay pay, double? received, bool gift})>(
      context: context,
      builder: (_) => _PayDialog(ticket: ticket, units: units, config: config),
    );

/// Cómo se cobra: efectivo, transferencia o regalo (no se cobra nada).
enum _Cobro { efectivo, transferencia, regalo }

class _PayDialog extends StatefulWidget {
  final MarketTicket ticket;
  final List<MarketUnit> units;
  final ValueListenable<AppConfig?>? config;
  const _PayDialog({required this.ticket, required this.units, this.config});

  @override
  State<_PayDialog> createState() => _PayDialogState();
}

class _PayDialogState extends State<_PayDialog> {
  _Cobro _cobro = _Cobro.efectivo;

  /// Con cuánto pagó (null = exacto).
  int? _received;

  MarketTicket get _t => widget.ticket;

  bool get _gift => _cobro == _Cobro.regalo;

  double get _total => _t.total(widget.units, allGift: _gift);

  @override
  void initState() {
    super.initState();
    // Si ya todo venía de regalo, se cobra como regalo.
    if (_t.total(widget.units) == 0) _cobro = _Cobro.regalo;
  }

  Future<void> _other() async {
    final v = await _askAmount(context, title: '¿Con cuánto paga?');
    if (v == null || !mounted) return;
    setState(() => _received = v < _total ? null : v);
  }

  Future<void> _special() async {
    await showMarketSpecialSheet(context, ticket: _t, units: widget.units);
    if (!mounted) return;
    setState(() {
      _received = null;
      // Todo quedó de regalo: no hay nada que cobrar.
      if (_t.total(widget.units) == 0) {
        _cobro = _Cobro.regalo;
      } else if (_cobro == _Cobro.regalo) {
        _cobro = _Cobro.efectivo;
      }
    });
  }

  void _choose(_Cobro c) => setState(() {
        _cobro = c;
        _received = null;
      });

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _t, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final total = _total;
    final listTotal = _t.listTotal(widget.units);
    final pieces = _t.pieces;
    final gifts = _gift ? pieces : _t.gifts;
    final options = cashOptions(total);
    final change = _received == null ? null : _received! - total;
    final short = MediaQuery.sizeOf(context).height < 640;
    final special = _gift || _t.hasSpecial;
    Widget choice(_Cobro c) => _PayChoice(
          emoji: const ['💵', '📲', '🎁'][c.index],
          label: const ['Efectivo', 'Transferencia', 'Regalo'][c.index],
          selected: _cobro == c,
          onTap: () => _choose(c),
        );
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(26, short ? 18 : 26, 26, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Total · $pieces ${pieces == 1 ? 'pieza' : 'piezas'}'
                '${gifts > 0 && !_gift ? ' · 🎁 $gifts de regalo' : ''}',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium!.copyWith(color: Pan.canela),
              ),
              Text(
                money(total),
                textAlign: TextAlign.center,
                style: theme.textTheme.displayMedium!.copyWith(
                  fontFamily: 'Fraunces',
                  fontWeight: FontWeight.w700,
                  color: Pan.caramelo,
                ),
              ),
              if (special && listTotal != total)
                Text(
                  'Precio normal ${money(listTotal)}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: Pan.canela,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
              // Con "Regalo" ya no hay precio que cambiar.
              if (_gift)
                const SizedBox(height: 8)
              else
                Center(
                  child: TextButton.icon(
                    onPressed: _special,
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label:
                        Text(_t.hasSpecial ? 'Cambiar regalos o precio' : 'Regalar algunas o cambiar precio'),
                  ),
                ),
              SizedBox(height: short ? 4 : 8),
              LayoutBuilder(
                builder: (context, c) => c.maxWidth >= 480
                    ? Row(
                        children: [
                          Expanded(child: choice(_Cobro.efectivo)),
                          const SizedBox(width: 10),
                          Expanded(child: choice(_Cobro.transferencia)),
                          const SizedBox(width: 10),
                          Expanded(child: choice(_Cobro.regalo)),
                        ],
                      )
                    : Column(
                        children: [
                          Row(
                            children: [
                              Expanded(child: choice(_Cobro.efectivo)),
                              const SizedBox(width: 12),
                              Expanded(child: choice(_Cobro.transferencia)),
                            ],
                          ),
                          const SizedBox(height: 10),
                          choice(_Cobro.regalo),
                        ],
                      ),
              ),
              const SizedBox(height: 16),
              AnimatedSize(
                duration: Motion.of(context, Motion.medio),
                curve: Motion.curva,
                alignment: Alignment.topCenter,
                child: switch (_cobro) {
                  _Cobro.regalo => _GiftBox(pieces: pieces, value: listTotal),
                  _Cobro.transferencia => _BankBox(config: widget.config),
                  _Cobro.efectivo => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('¿Con cuánto paga?', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final o in options)
                              _CashChip(
                                label: o == options.first ? 'Exacto' : money(o),
                                selected: o == options.first ? _received == null : _received == o,
                                onTap: () => setState(() => _received = o == options.first ? null : o),
                              ),
                            _CashChip(label: 'Otro', selected: false, onTap: _other),
                          ],
                        ),
                        const SizedBox(height: 14),
                        AnimatedSwitcher(
                          duration: Motion.of(context, Motion.rapido),
                          child: change == null || change <= 0
                              ? const SizedBox(key: ValueKey('sin-cambio'), height: 0)
                              : Container(
                                  key: ValueKey(change),
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: Pan.salviaClara,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.payments_rounded, color: Pan.salvia),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text('Su cambio',
                                            style: theme.textTheme.titleMedium!
                                                .copyWith(color: const Color(0xFF2E4B24))),
                                      ),
                                      Text(
                                        money(change),
                                        style: theme.textTheme.headlineMedium!
                                            .copyWith(color: const Color(0xFF2E4B24)),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                },
              ),
              const SizedBox(height: 18),
              HoneyButton(
                label: switch (_cobro) {
                  _Cobro.efectivo => 'Listo, cobrado',
                  _Cobro.transferencia => 'Ya transfirió',
                  _Cobro.regalo => 'Listo, regalado',
                },
                icon: Icons.check_rounded,
                onPressed: () => Navigator.pop(
                  context,
                  (
                    pay: _cobro == _Cobro.transferencia ? MarketPay.transferencia : MarketPay.efectivo,
                    received: _cobro == _Cobro.efectivo ? _received?.toDouble() : null,
                    gift: _gift,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Volver a la cuenta')),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pide una cantidad en pesos (enteros). Null = canceló.
Future<int?> _askAmount(BuildContext context, {required String title, String? helper}) {
  final c = TextEditingController();
  return showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        decoration: InputDecoration(prefixText: r'$ ', helperText: helper, helperMaxLines: 2),
        onSubmitted: (s) => Navigator.pop(ctx, int.tryParse(s)),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text)), child: const Text('Listo')),
      ],
    ),
  );
}

/// "Regalo": no se cobra, pero sale de lo que llevas y se ve en Ventas.
class _GiftBox extends StatelessWidget {
  final int pieces;
  final double value;
  const _GiftBox({required this.pieces, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      decoration: BoxDecoration(color: Pan.mielClara, borderRadius: BorderRadius.circular(18)),
      child: Row(
        children: [
          const Text('🎁', style: TextStyle(fontSize: 30)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  pieces == 1 ? 'Se regala sin cobrar' : 'Se regalan sin cobrar',
                  style: theme.textTheme.titleMedium!.copyWith(color: Pan.tostado),
                ),
                Text(
                  pieces == 1
                      ? 'Sale de lo que llevas y en Ventas se ve como regalo'
                          '${value > 0 ? ' (vale ${money(value)})' : ''}.'
                      : 'Salen de lo que llevas y en Ventas se ven como regalo'
                          '${value > 0 ? ' (valen ${money(value)})' : ''}.',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Regalar algunas piezas o cobrarlas a otro precio
// ---------------------------------------------------------------------------

/// Hoja para regalar piezas de la cuenta o cobrarlas a otro precio. Cambia
/// [ticket] directo (se ve al momento en la cuenta y en "Cobrar").
Future<void> showMarketSpecialSheet(
  BuildContext context, {
  required MarketTicket ticket,
  required List<MarketUnit> units,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.88, maxWidth: 640),
          child: MarketSpecialSheet(ticket: ticket, units: units),
        ),
      ),
    );

class MarketSpecialSheet extends StatelessWidget {
  final MarketTicket ticket;
  final List<MarketUnit> units;
  const MarketSpecialSheet({super.key, required this.ticket, required this.units});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: ticket,
      builder: (context, _) {
        final lines = ticket.ticketLines(units);
        final total = ticket.total(units);
        final listTotal = ticket.listTotal(units);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 14, 4),
              child: Row(
                children: [
                  Expanded(child: Text('Regalar o cambiar precio', style: theme.textTheme.headlineSmall)),
                  if (ticket.hasSpecial)
                    TextButton(onPressed: ticket.resetSpecial, child: const Text('Todo normal')),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
              child: Text(
                'Para darte a conocer: lo que regales o des más barato sale de lo que llevas '
                'y en Ventas se ve aparte.',
                style: theme.textTheme.bodySmall,
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                itemCount: lines.length,
                separatorBuilder: (_, _) => const Divider(height: 18),
                itemBuilder: (context, i) => _SpecialLine(line: lines[i], ticket: ticket),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 6, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text('Total', style: theme.textTheme.titleMedium!.copyWith(color: Pan.canela)),
                      ),
                      if (listTotal != total) ...[
                        Text(
                          money(listTotal),
                          style: theme.textTheme.bodyMedium!.copyWith(
                            color: Pan.canela,
                            fontWeight: FontWeight.w700,
                            decoration: TextDecoration.lineThrough,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      AnimatedCount(
                        money(total),
                        alignment: Alignment.centerRight,
                        style: theme.textTheme.headlineMedium!.copyWith(color: Pan.caramelo),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  HoneyButton(
                    label: 'Listo',
                    icon: Icons.check_rounded,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Un pan de la cuenta: a qué precio se cobra y cuántas van de regalo.
class _SpecialLine extends StatelessWidget {
  final TicketLine line;
  final MarketTicket ticket;
  const _SpecialLine({required this.line, required this.ticket});

  Future<void> _otherPrice(BuildContext context) async {
    final u = line.unit;
    final v = await _askAmount(
      context,
      title: 'Precio por pieza',
      helper: 'Normal ${money(u.price)}. Con \$0 se regalan todas.',
    );
    if (v == null) return;
    if (v == 0) {
      ticket.setPrice(u.key, null, normal: u.price);
      ticket.setGifts(u.key, line.qty);
    } else {
      ticket.setPrice(u.key, v.toDouble(), normal: u.price);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final u = line.unit;
    final key = u.key;
    final emoji = u.flavor.isEmpty ? productArt(u.item.name).$1 : flavorEmoji(u.flavor);
    final quick = quickPrices(u.price);
    final custom = !quick.contains(line.price);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Pan.crema, borderRadius: BorderRadius.circular(13)),
              child: Text(emoji, style: const TextStyle(fontSize: 22)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(u.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text(
                    '${line.qty} ${line.qty == 1 ? 'pieza' : 'piezas'} · normal ${money(u.price)} c/u',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Text(
              line.paid == 0 ? 'Regalo' : money(line.total),
              style: theme.textTheme.titleMedium!.copyWith(color: Pan.caramelo),
            ),
          ],
        ),
        const SizedBox(height: 10),
        AnimatedSize(
          duration: Motion.of(context, Motion.rapido),
          alignment: Alignment.topCenter,
          child: line.paid == 0
              ? const SizedBox(width: double.infinity)
              : LayoutBuilder(builder: (context, c) {
                  final label = Text(line.gifts > 0 ? 'Las demás a' : 'Cobrar a',
                      style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700));
                  final chips = Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in quick)
                        _CashChip(
                          label: money(p),
                          selected: line.price == p,
                          onTap: () => ticket.setPrice(key, p, normal: u.price),
                        ),
                      _CashChip(
                        label: custom ? money(line.price) : 'Otro',
                        selected: custom,
                        onTap: () => _otherPrice(context),
                      ),
                    ],
                  );
                  // En el celular el texto va arriba, para que los precios quepan en un renglón.
                  if (c.maxWidth < 440) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [label, const SizedBox(height: 6), chips],
                    );
                  }
                  return Row(
                    children: [
                      SizedBox(width: 92, child: label),
                      Expanded(child: chips),
                    ],
                  );
                }),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Text('🎁', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                line.gifts == 0
                    ? 'De regalo: ninguna'
                    : line.paid == 0
                        ? 'De regalo: todas'
                        : 'De regalo: ${line.gifts} de ${line.qty}',
                style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            QtyStepper(
              qty: line.gifts,
              size: 36,
              onAdd: () => ticket.setGifts(key, line.gifts + 1),
              onRemove: () => ticket.setGifts(key, line.gifts - 1),
            ),
          ],
        ),
      ],
    );
  }
}

class _PayChoice extends StatelessWidget {
  final String emoji;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _PayChoice({required this.emoji, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        haptic: true,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.rapido),
          height: 64,
          decoration: BoxDecoration(
            color: selected ? Pan.mielClara : Pan.crema,
            borderRadius: BorderRadius.circular(18),
            border:
                Border.all(color: selected ? Pan.miel : const Color(0xFFE6D6BC), width: selected ? 2.5 : 1.4),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 8),
              // En el celular "Transferencia" se achica un poco en vez de cortarse.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                      color: selected ? Pan.tostado : Pan.cacao,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

class _CashChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _CashChip({required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        haptic: true,
        scale: 0.93,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.rapido),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? Pan.caramelo : Pan.papel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? Pan.caramelo : const Color(0xFFDCC7A6), width: 1.4),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 16,
              color: selected ? Colors.white : Pan.tostado,
            ),
          ),
        ),
      );
}

/// Datos para transferir (los de Ajustes), grandes para que el cliente los copie.
/// Si llegan tarde o los cambias en tu celular, salen sin cerrar el cobro.
class _BankBox extends StatelessWidget {
  final ValueListenable<AppConfig?>? config;
  const _BankBox({this.config});

  @override
  Widget build(BuildContext context) {
    final live = config;
    if (live == null) return _box(context, null);
    return ValueListenableBuilder<AppConfig?>(
      valueListenable: live,
      builder: (context, c, _) => _box(context, c),
    );
  }

  Widget _box(BuildContext context, AppConfig? c) {
    final theme = Theme.of(context);
    if (c == null || c.clabe.trim().isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(18)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Cuando veas la transferencia en tu banco, toca "Ya transfirió".',
                style: theme.textTheme.bodyMedium),
            const SizedBox(height: 6),
            Text(
              '¿No sale tu cuenta? Revisa el internet de este aparato y que tu CLABE esté en '
              'Ajustes → Datos para transferencia.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Transfiere a', style: theme.textTheme.bodySmall),
          if (c.bankName.isNotEmpty) Text(c.bankName, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SelectableText(
            _groups(c.clabe.trim()),
            style: theme.textTheme.headlineSmall!.copyWith(letterSpacing: 1.2, color: Pan.tostado),
          ),
          if (c.accountHolder.isNotEmpty)
            Text('A nombre de ${c.accountHolder}', style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  /// La CLABE de 4 en 4 para leerla fácil: "0121 8000 1234 5678 90".
  static String _groups(String s) {
    final digits = s.replaceAll(' ', '');
    final b = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && i % 4 == 0) b.write(' ');
      b.write(digits[i]);
    }
    return b.toString();
  }
}

/// "¡Gracias!" después de cobrar, con el cambio grande. Se va solo.
class _ThanksOverlay extends StatelessWidget {
  final double total;
  final double? change;

  /// No se cobró nada (fue regalo).
  final bool gift;
  final VoidCallback onClose;
  final VoidCallback onUndo;
  const _ThanksOverlay({
    super.key,
    required this.total,
    required this.change,
    this.gift = false,
    required this.onClose,
    required this.onUndo,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ch = change;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: ColoredBox(
        color: Pan.crema.withValues(alpha: 0.96),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FloatingBear(size: 132),
                const SizedBox(height: 18),
                Text('¡Gracias!',
                    style: theme.textTheme.displayMedium!
                        .copyWith(fontFamily: 'Fraunces', fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Que disfrutes tu pan 🥐',
                    style: theme.textTheme.titleLarge!.copyWith(color: Pan.canela)),
                const SizedBox(height: 18),
                if (ch != null && ch > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                    decoration:
                        BoxDecoration(color: Pan.salviaClara, borderRadius: BorderRadius.circular(22)),
                    child: Column(
                      children: [
                        Text('Su cambio',
                            style: theme.textTheme.titleMedium!.copyWith(color: const Color(0xFF2E4B24))),
                        Text(money(ch),
                            style: theme.textTheme.displaySmall!.copyWith(color: const Color(0xFF2E4B24))),
                      ],
                    ),
                  )
                else
                  Text(gift ? 'Regalo anotado 🎁' : 'Cobrado ${money(total)} ✓',
                      style: theme.textTheme.titleMedium),
                const SizedBox(height: 14),
                TextButton.icon(
                  onPressed: onUndo,
                  icon: const Icon(Icons.history_rounded),
                  label: Text(gift ? 'Deshacer regalo' : 'Deshacer venta'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sin mercadito abierto
// ---------------------------------------------------------------------------

class _NoMarket extends StatelessWidget {
  final bool asCaja;
  final VoidCallback onExit;
  final String? title;
  final String? message;
  const _NoMarket({super.key, required this.asCaja, required this.onExit, this.title, this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Pan.crema,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: FadeSlideIn(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const FloatingBear(size: 140),
                    const SizedBox(height: 22),
                    Text(
                      title ?? 'El mercadito está cerrado',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message ??
                          (asCaja
                              ? 'Cuando lo abras en tu celular (Panel → Mercadito → Abrir mercadito), '
                                  'aquí aparece la caja solita.'
                              : 'Ábrelo desde Mercadito en tu panel.'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge!.copyWith(color: Pan.canela),
                    ),
                    const SizedBox(height: 26),
                    TextButton.icon(
                      onPressed: onExit,
                      icon: Icon(asCaja ? Icons.logout_rounded : Icons.arrow_back_rounded),
                      label: Text(asCaja ? 'Cerrar sesión' : 'Volver'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Ventas de hoy (también lo usa el panel del dueño)
// ---------------------------------------------------------------------------

/// Lista de ventas con su hora; se puede cancelar una (y el dueño, volver a ponerla).
class MarketSalesSheet extends StatelessWidget {
  final List<MarketSale> sales;
  final void Function(String id) onCancel;

  /// Solo el dueño: volver a poner una venta cancelada.
  final bool canRestore;
  final void Function(String id)? onRestore;
  const MarketSalesSheet({
    super.key,
    required this.sales,
    required this.onCancel,
    this.canRestore = false,
    this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = MarketSummary.of(sales);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ventas', style: theme.textTheme.headlineSmall),
                  Text(
                    '${s.sales} ${s.sales == 1 ? 'venta' : 'ventas'} · ${s.pieces} '
                    '${s.pieces == 1 ? 'pieza' : 'piezas'} · ${money(s.total)}'
                    '${s.gifts > 0 ? ' · 🎁 ${s.gifts} de regalo' : ''}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            if (sales.isEmpty)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Text('Todavía no hay ventas.', textAlign: TextAlign.center),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                  itemCount: sales.length,
                  separatorBuilder: (_, _) => const Divider(height: 1, indent: 16, endIndent: 16),
                  itemBuilder: (context, i) => MarketSaleTile(
                    sale: sales[i],
                    onCancel: () => _confirmCancel(context, sales[i]),
                    onRestore: canRestore && onRestore != null ? () => onRestore!(sales[i].id) : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context, MarketSale s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cancelar esta venta?'),
        content: Text(
            '${saleItemsLabel(s.items)} · ${saleTotalLabel(s)}\n\nSus panes vuelven a estar disponibles.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, cancelar')),
        ],
      ),
    );
    if (ok == true) onCancel(s.id);
  }
}

/// Una venta: hora, panes, total y cómo pagó.
class MarketSaleTile extends StatelessWidget {
  final MarketSale sale;
  final VoidCallback? onCancel;
  final VoidCallback? onRestore;
  const MarketSaleTile({super.key, required this.sale, this.onCancel, this.onRestore});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = sale;
    final time = s.at == null ? '' : DateFormat('h:mm a', 'es_MX').format(s.at!);
    final strike = s.cancelled ? TextDecoration.lineThrough : null;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: s.cancelled
              ? Pan.harina
              : s.isGift
                  ? Pan.mielClara
                  : (s.pay == MarketPay.efectivo ? Pan.salviaClara : Pan.cieloClaro),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Text(s.isGift ? '🎁' : (s.pay == MarketPay.efectivo ? '💵' : '📲'),
            style: const TextStyle(fontSize: 20)),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              saleTotalLabel(s),
              style: theme.textTheme.titleMedium!.copyWith(decoration: strike),
            ),
          ),
          if (s.pending)
            const Tooltip(
              message: 'Guardada en la tablet; se sube cuando haya señal',
              child: Icon(Icons.upload_rounded, size: 18, color: Pan.caramelo),
            ),
          const SizedBox(width: 6),
          Text(time, style: theme.textTheme.bodySmall),
        ],
      ),
      subtitle: Text(
        '${saleItemsLabel(s.items)}${s.cancelled ? ' · Cancelada' : ''}'
        '${!s.cancelled && s.change != null && s.change! > 0 ? ' · pagó con ${money(s.received!)}' : ''}',
        style: theme.textTheme.bodySmall!.copyWith(decoration: strike),
      ),
      trailing: s.cancelled
          ? (onRestore == null
              ? null
              : IconButton(
                  tooltip: 'Volver a ponerla', onPressed: onRestore, icon: const Icon(Icons.history_rounded)))
          : (onCancel == null
              ? null
              : IconButton(
                  tooltip: 'Cancelar venta',
                  onPressed: onCancel,
                  icon: const Icon(Icons.block_rounded, color: Pan.terracota),
                )),
    );
  }
}

/// "Regalo" si no se cobró nada; si no, el total.
String saleTotalLabel(MarketSale s) => s.isGift ? 'Regalo' : money(s.total);

/// Los panes de una venta, con lo regalado y lo que se dio a otro precio:
/// "2 Chocolatín, 1 Chocolatín de regalo, 3 Donas (3 Glaseado) a $20 c/u".
String saleItemsLabel(List<OrderItem> items) => items
    .map((it) => it.isGift
        ? '${itemLabel(it)} de regalo'
        : it.specialPrice
            ? '${itemLabel(it)} a ${money(it.price)} c/u'
            : itemLabel(it))
    .join(', ');

/// "🎁 Regalaste 6 (valían $180) · 3 a otro precio (−$15)". Vacío si no hubo.
String marketPromoLabel(MarketSummary s) => [
      if (s.gifts > 0) '🎁 Regalaste ${s.gifts} (valían ${money(s.giftValue)})',
      if (s.discounted > 0)
        '${s.discounted} a otro precio '
            '(${s.discount >= 0 ? '−' : '+'}${money(s.discount.abs())})',
    ].join(' · ');
