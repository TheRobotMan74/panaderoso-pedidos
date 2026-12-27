import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/cart.dart';
import '../../logic/chat.dart';
import '../../logic/day_requests.dart';
import '../../logic/schedule.dart';
import '../../logic/stock.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../../web/web_app_banner.dart';
import '../credit_widgets.dart';
import '../feedback_widgets.dart';
import '../format.dart';
import '../product_image.dart';
import '../promo_widgets.dart';
import '../profile_page.dart';
import '../pickup_widgets.dart';
import '../push_reminder.dart';
import '../stock_widgets.dart';
import '../theme.dart';
import '../update_gate_widgets.dart';
import '../widgets.dart';
import '../chat/chat_page.dart';
import 'bear_secret.dart';
import 'checkout_page.dart';
import 'contact_card.dart';
import 'day_request_sheet.dart';
import 'delivery_limit_notice.dart';
import 'flavor_picker.dart';
import 'my_orders_page.dart';
import 'product_detail_page.dart';
import '../../services/push.dart';

class CustomerHome extends StatefulWidget {
  final AppUser user;
  const CustomerHome({super.key, required this.user});

  @override
  State<CustomerHome> createState() => _CustomerHomeState();
}

class _CustomerHomeState extends State<CustomerHome> {
  final _cart = Cart();
  int _tab = 0;

  /// Al girar o desdoblar, el contenido se "muda" entre la barra de abajo y la de
  /// un lado sin volver a empezar (no se pierde dónde ibas en la lista).
  final _contentKey = GlobalKey();

  /// El secreto del oso (agitar el celular o tocar 7 veces "Panaderoso").
  final _secret = GlobalKey<BearSecretState>();

  /// Para avisar en la barra del carrito si a su casa hay pedido mínimo (o no llegamos).
  late final Stream<AppConfig> _config = Repo.instance.config();

  /// Para el aviso de versión nueva de arriba (si el dueño exige la app al día).
  late final Stream<AppConfig> _configTop = Repo.instance.config();

  /// Lo que la barra del carrito dice en vez de "Elige día y horario" (null = eso):
  /// si a su casa hay pedido mínimo, si no llegamos, o si vive lejos y paga más envío.
  String? _cartNote(AppConfig? cfg) {
    final r = cfg?.shipping;
    if (cfg == null || r == null || _cart.isEmpty || !(r.hasLimits || (r.enabled && r.hasFarCharge))) return null;
    final home = widget.user.addresses.firstOrNull;
    final km = r.tripKm(
      baseLat: cfg.baseLat,
      baseLng: cfg.baseLng,
      homeLat: home?.lat ?? widget.user.lat,
      homeLng: home?.lng ?? widget.user.lng,
    );
    if (km == null) return null;
    final items = _cart.items;
    final quote = r.quoteFor(km: km, pieces: r.countedPieces(items));
    return cartBarNote(r.limitForItems(km: km, items: items), farFee: quote.far > 0 ? quote.fee : 0, km: km);
  }

  @override
  void initState() {
    super.initState();
    // Tocar el aviso de "te contestaron" abre el chat.
    Push.onChatTap = _openChatFromPush;
  }

  void _openChatFromPush(String _) {
    if (mounted) openCustomerChat(context, widget.user.uid);
  }

  @override
  void dispose() {
    if (Push.onChatTap == _openChatFromPush) Push.onChatTap = null;
    _cart.dispose();
    super.dispose();
  }

  /// El día (y la hora) que pidió y ya abrimos: el pedido se abre con ellos puestos.
  String? _askedDate;
  String? _askedSlot;

  /// Y si lo pidió con entrega especial (por ejemplo en Acuity) en un día a domicilio.
  String? _askedPlace;

  void _openCheckout() async {
    final placed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CheckoutPage(
          user: widget.user,
          cart: _cart,
          initialDate: _askedDate,
          initialSlot: _askedSlot,
          initialPlace: _askedPlace,
        ),
      ),
    );
    if (placed == true && mounted) {
      setState(() {
        _tab = 1;
        _askedDate = null;
        _askedSlot = null;
        _askedPlace = null;
      });
    }
  }

  /// "Pedir esto" de la tarjeta "¡Abrimos el día que pediste!": llena el carrito
  /// con el pan que sugirió y abre el pedido con el día y la hora puestos. Los
  /// panes con sabores abren su hojita para que elija (si solo hay un sabor, va ese).
  Future<void> _orderAsked(DayRequest r, DeliveryDay day, List<Product> products) async {
    _askedDate = day.date;
    _askedSlot = slotForRequest(r, day);
    // Pidió en un lugar (Acuity) y ese día es a domicilio: queda puesta la entrega
    // especial ahí (si el dueño deja elegir ese lugar; si no, va a su dirección).
    _askedPlace = day.pickup == null && r.place.isNotEmpty ? r.place : null;
    // Si dejó todo listo (y no se pudo hacer solo), va el mismo pan con sus sabores.
    if (r.order != null && _cart.fillFrom(r.order!.items, products) > 0) {
      _openCheckout();
      return;
    }
    final items = requestProducts(r, products);
    for (final (p, n) in items) {
      if (!p.hasFlavors) {
        _cart.setQty(p, n);
      } else if (p.flavors.length == 1) {
        _cart.setFlavorQty(p, p.flavors.first, n);
      }
    }
    for (final (p, _) in items) {
      if (p.hasFlavors && p.flavors.length > 1 && _cart.qtyOf(p.id) == 0 && mounted) {
        await showFlavorSheet(context, p, _cart);
      }
    }
    if (!mounted) return;
    if (_cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Elige tu pan aquí abajo. Ya te dejamos puesto el ${dayLabel(r.date)}.'),
      ));
      return;
    }
    _openCheckout();
  }

  void _openMenu(String v) {
    if (v == 'perfil') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProfilePage(uid: widget.user.uid, existing: widget.user, editing: true),
        ),
      );
    } else if (v == 'chat') {
      openCustomerChat(context, widget.user.uid);
    } else if (v == 'idea') {
      showSuggestSheet(context, widget.user);
    } else if (v == 'dia') {
      showDayRequestSheet(context, widget.user);
    } else if (v == 'salir') {
      signOutAndForgetPush();
    }
  }

  /// En la versión web arriba va la invitación a bajar la app o a activar los avisos.
  /// En Android, si tiene apagadas las notificaciones, el recordatorio para prenderlas.
  /// Y hasta arriba, si hay versión nueva de la app, el aviso para actualizar.
  Widget _withWebBanner(Widget body) => Column(children: [
        StreamBuilder<AppConfig>(
          stream: _configTop,
          builder: (context, cfg) => UpdateBanner(forced: cfg.data?.forceUpdate ?? true),
        ),
        kIsWeb ? WebAppBanner(user: widget.user) : const PushReminder(),
        Expanded(child: body),
      ]);

  @override
  Widget build(BuildContext context) {
    // Tablet o plegable abierto: las secciones van en una barra a la izquierda.
    final wide = Ancho.barra(context);
    final content = KeyedSubtree(
      key: _contentKey,
      child: _withWebBanner(Stack(
        children: [
          Positioned.fill(
            child: FadeThroughSwitcher(
              child: _tab == 0
                  ? _Catalog(key: const ValueKey('pan'), cart: _cart, user: widget.user, onOrderAsked: _orderAsked)
                  : MyOrdersPage(
                      key: const ValueKey('pedidos'),
                      uid: widget.user.uid,
                      user: widget.user,
                      homeLat: widget.user.lat,
                      homeLng: widget.user.lng,
                    ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 12,
            // En pantalla ancha la barra del carrito no se estira de lado a lado.
            child: MaxWidth(
              maxWidth: 560,
              child: StreamBuilder<AppConfig>(
                stream: _config,
                builder: (context, cfg) => ListenableBuilder(
                  listenable: _cart,
                  builder: (context, _) => _CartBar(
                    visible: _tab == 0 && !_cart.isEmpty,
                    pieces: _cart.pieces,
                    total: _cart.subtotal,
                    note: _cartNote(cfg.data),
                    onTap: _openCheckout,
                  ),
                ),
              ),
            ),
          ),
        ],
      )),
    );
    final scaffold = Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        // Tocarlo 7 veces seguidas saca al oso con un chiste.
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _secret.currentState?.tap(),
          child: AnimatedCount(
            _tab == 0 ? 'Panaderoso' : 'Mis pedidos',
            style: Theme.of(context).appBarTheme.titleTextStyle,
          ),
        ),
        actions: [
          ChatButton(uid: widget.user.uid),
          PopupMenuButton<String>(
            tooltip: 'Menú',
            offset: const Offset(0, 52),
            onSelected: _openMenu,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'chat',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.forum_rounded),
                  title: Text('Mandar mensaje'),
                ),
              ),
              PopupMenuItem(
                value: 'dia',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit_calendar_rounded),
                  title: Text('Pedir para otro día'),
                ),
              ),
              PopupMenuItem(
                value: 'idea',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.lightbulb_rounded),
                  title: Text('Sugerir un pan'),
                ),
              ),
              PopupMenuItem(
                value: 'perfil',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.home_rounded),
                  title: Text('Mis datos y direcciones'),
                ),
              ),
              PopupMenuItem(
                value: 'salir',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout_rounded),
                  title: Text('Cerrar sesión'),
                ),
              ),
            ],
            child: const Padding(
              padding: EdgeInsets.only(right: 16),
              child: BearLogo(size: 40),
            ),
          ),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: _tab,
                  onDestinationSelected: (i) => setState(() => _tab = i),
                  labelType: NavigationRailLabelType.all,
                  backgroundColor: Pan.papel,
                  groupAlignment: -0.9,
                  destinations: [
                    for (final d in _dests)
                      NavigationRailDestination(
                          icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: Text(d.label)),
                  ],
                ),
                const VerticalDivider(width: 1, thickness: 1, color: Pan.harina),
                Expanded(child: content),
              ],
            )
          : content,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: [
                for (final d in _dests)
                  NavigationDestination(
                      icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
              ],
            ),
    );
    // Agitar el celular (o los 7 toques) saca al oso con un chiste de pan.
    return BearSecret(key: _secret, child: scaffold);
  }

  static const _dests = [
    (icon: Icons.bakery_dining_outlined, selectedIcon: Icons.bakery_dining, label: 'Pan'),
    (icon: Icons.receipt_long_outlined, selectedIcon: Icons.receipt_long, label: 'Mis pedidos'),
  ];
}

/// Botón "Chat" de arriba: abre el chat con el dueño. Lleva el numerito de
/// mensajes nuevos cuando te contestan.
class ChatButton extends StatelessWidget {
  final String uid;
  const ChatButton({super.key, required this.uid});

  @override
  Widget build(BuildContext context) => StreamBuilder<ChatThread?>(
        stream: Repo.instance.chat(uid),
        builder: (context, snap) => ChatButtonView(
          unread: unreadFor(snap.data, asOwner: false),
          onTap: () => openCustomerChat(context, uid),
        ),
      );
}

class ChatButtonView extends StatelessWidget {
  final int unread;
  final VoidCallback onTap;
  const ChatButtonView({super.key, required this.unread, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 10),
        child: Tooltip(
          message: 'Mandar mensaje',
          child: Badge(
            isLabelVisible: unread > 0,
            label: Text('$unread'),
            offset: const Offset(-2, -2),
            child: Material(
              color: unread > 0 ? Pan.miel : Pan.mielClara,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(12, 8, 14, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.forum_rounded, size: 20, color: Pan.cacao),
                      SizedBox(width: 6),
                      Text('Chat',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Pan.cacao)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Barra flotante del carrito: entra desde abajo y "brinca" cuando agregas algo.
class _CartBar extends StatefulWidget {
  final bool visible;
  final int pieces;
  final double total;

  /// Aviso en vez de "Elige día y horario" (p. ej. el pedido mínimo a su casa).
  final String? note;
  final VoidCallback onTap;
  const _CartBar({
    required this.visible,
    required this.pieces,
    required this.total,
    this.note,
    required this.onTap,
  });

  @override
  State<_CartBar> createState() => _CartBarState();
}

class _CartBarState extends State<_CartBar> with SingleTickerProviderStateMixin {
  late final _bump = AnimationController(vsync: this, duration: const Duration(milliseconds: 360));

  @override
  void didUpdateWidget(_CartBar old) {
    super.didUpdateWidget(old);
    if (widget.pieces > old.pieces && old.pieces > 0 && !Motion.off(context)) {
      _bump.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _bump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.medio);
    return IgnorePointer(
      ignoring: !widget.visible,
      child: AnimatedSlide(
        offset: widget.visible ? Offset.zero : const Offset(0, 1.6),
        duration: d,
        curve: widget.visible ? Motion.rebote : Curves.easeIn,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1 : 0,
          duration: d,
          child: AnimatedBuilder(
            animation: _bump,
            builder: (context, child) {
              // Sube a 1.05 y regresa, como un latido.
              final t = _bump.value;
              final s = 1 + 0.05 * (t < 0.4 ? t / 0.4 : (1 - t) / 0.6);
              return Transform.scale(scale: s, child: child);
            },
            child: Pressable(
              onTap: widget.onTap,
              haptic: true,
              child: Container(
                height: 64,
                padding: const EdgeInsets.fromLTRB(10, 8, 20, 8),
                decoration: BoxDecoration(
                  color: Pan.cacao,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: const [
                    BoxShadow(color: Color(0x553B2A1E), blurRadius: 22, offset: Offset(0, 10)),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: const BoxDecoration(gradient: Pan.gradienteMiel, shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: AnimatedCount(
                        '${widget.pieces}',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Pan.cacao),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Ver mi pedido',
                              style: TextStyle(color: Pan.crema, fontWeight: FontWeight.w800, fontSize: 16)),
                          Text(
                            widget.note ?? 'Elige día y horario',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: widget.note == null ? const Color(0xFFCDB89C) : Pan.mielClara,
                              fontSize: 12.5,
                              fontWeight: widget.note == null ? null : FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AnimatedCount(
                      money(widget.total),
                      style: const TextStyle(
                        fontFamily: 'Fraunces',
                        fontWeight: FontWeight.w700,
                        fontSize: 20,
                        color: Pan.miel,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.chevron_right_rounded, color: Pan.miel),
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

class _Catalog extends StatelessWidget {
  final Cart cart;
  final AppUser user;
  final OrderAsked onOrderAsked;
  const _Catalog({super.key, required this.cart, required this.user, required this.onOrderAsked});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Product>>(
      stream: Repo.instance.products(),
      builder: (context, snap) {
        if (!snap.hasData) return const SkeletonList(withImage: true, count: 5);
        final products = snap.data!;
        if (products.isEmpty) {
          return const EmptyState(
            title: 'El horno se está calentando',
            message: 'Todavía no hay productos. Vuelve prontito.',
          );
        }
        final first = user.name.trim().split(' ').first;
        return ListenableBuilder(
          listenable: cart,
          builder: (context, _) => LayoutBuilder(builder: (context, c) {
            // Tablet o plegable abierto: los panes van de dos en dos.
            final cols = c.maxWidth >= Ancho.dosColumnas ? 2 : 1;
            final rows = (products.length / cols).ceil();
            final pad = ReadableList.pad(
              c.maxWidth,
              const EdgeInsets.fromLTRB(16, 4, 16, 110),
              maxWidth: cols == 2 ? Ancho.menu : Ancho.lectura,
            );
            return ListView.builder(
              padding: pad,
              itemCount: rows + 2,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return FadeSlideIn(
                    child: _Welcome(name: first, user: user, products: products, onOrderAsked: onOrderAsked),
                  );
                }
                if (i == rows + 1) {
                  // Al final del menú: reseñas escogidas por el dueño, "Sugiere un pan"
                  // y el contacto (nombre y número para escribir o llamar).
                  return FadeSlideIn(
                    index: i,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const FeaturedReviews(),
                        DayRequestCard(user: user),
                        SuggestBreadCard(user: user),
                        const SectionTitle('Contacto'),
                        ContactCard(uid: user.uid),
                      ],
                    ),
                  );
                }
                if (cols == 1) {
                  return FadeSlideIn(index: i, child: _ProductCard(product: products[i - 1], cart: cart));
                }
                final a = products[(i - 1) * 2];
                final b = (i - 1) * 2 + 1 < products.length ? products[(i - 1) * 2 + 1] : null;
                return FadeSlideIn(
                  index: i,
                  // Las dos tarjetas de la fila quedan del mismo alto.
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _ProductCard(product: a, cart: cart)),
                        const SizedBox(width: 12),
                        Expanded(child: b == null ? const SizedBox() : _ProductCard(product: b, cart: cart)),
                      ],
                    ),
                  ),
                );
              },
            );
          }),
        );
      },
    );
  }
}

/// Saludo y banner de miel arriba del catálogo.
class _Welcome extends StatelessWidget {
  final String name;
  final AppUser user;
  final List<Product> products;
  final OrderAsked onOrderAsked;
  const _Welcome({required this.name, required this.user, required this.products, required this.onOrderAsked});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name.isEmpty ? '${greeting(DateTime.now())} 👋' : '${greeting(DateTime.now())}, $name 👋',
            style: theme.textTheme.bodyLarge!.copyWith(color: Pan.canela, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text('¿Qué se te antoja hoy?', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
            decoration: BoxDecoration(
              gradient: Pan.gradienteMiel,
              borderRadius: BorderRadius.circular(Pan.radio),
              boxShadow: const [
                BoxShadow(color: Color(0x40E8960F), blurRadius: 18, offset: Offset(0, 8)),
              ],
            ),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Recién horneado',
                          style: TextStyle(
                              fontFamily: 'Fraunces',
                              fontWeight: FontWeight.w700,
                              fontSize: 21,
                              color: Pan.cacao)),
                      SizedBox(height: 4),
                      Text('Arma tu pedido y te lo llevamos calientito a tu puerta.',
                          style: TextStyle(color: Color(0xFF5A3A12), fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.35),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Text('🥐', style: TextStyle(fontSize: 34, height: 1)),
                ),
              ],
            ),
          ),
          AskedDayReady(user: user, products: products, onOrder: onOrderAsked),
          ReviewPrompt(user: user),
          LoyaltyCardView(uid: user.uid),
          CreditBanner(uid: user.uid),
          const _NextDayStock(),
          const _PickupDays(),
          _NoDaysCard(user: user),
          const SizedBox(height: 6),
          const SectionTitle('Nuestro pan'),
        ],
      ),
    );
  }
}

/// Si no hay ningún día abierto, arriba sale "Todavía no hay días abiertos: sugiere uno".
class _NoDaysCard extends StatelessWidget {
  final AppUser user;
  const _NoDaysCard({required this.user});

  @override
  Widget build(BuildContext context) => StreamBuilder<List<DeliveryDay>>(
        stream: Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now())),
        builder: (context, snap) {
          final none = snap.hasData && orderableDays(snap.data!, DateTime.now()).isEmpty;
          return AnimatedSize(
            duration: Motion.of(context, Motion.medio),
            curve: Motion.curva,
            alignment: Alignment.topCenter,
            child: none ? DayRequestCard(user: user, noDays: true) : const SizedBox(width: double.infinity),
          );
        },
      );
}

/// Días especiales que vienen: "Viernes 28: entrega en FIME, no a domicilio".
class _PickupDays extends StatelessWidget {
  const _PickupDays();

  @override
  Widget build(BuildContext context) => StreamBuilder<List<DeliveryDay>>(
        stream: Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now())),
        builder: (context, snap) {
          final days = upcomingPickupDays(snap.data ?? const [], DateTime.now());
          return AnimatedSize(
            duration: Motion.of(context, Motion.medio),
            curve: Motion.curva,
            alignment: Alignment.topCenter,
            child: Column(
              children: [
                for (final d in days.take(3)) PickupDayNotice(day: d, margin: const EdgeInsets.only(top: 12)),
              ],
            ),
          );
        },
      );
}

/// Contador en vivo del próximo día de entrega: "Para el lunes 23 quedan 40 panes".
/// Solo aparece si el dueño le puso cupo a ese día.
class _NextDayStock extends StatelessWidget {
  const _NextDayStock();

  @override
  Widget build(BuildContext context) {
    final today = dateKey(DateTime.now());
    return StreamBuilder<List<DeliveryDay>>(
      stream: Repo.instance.deliveryDays(fromDate: today),
      builder: (context, daysSnap) => StreamBuilder<Map<String, DayStock>>(
        stream: Repo.instance.dayStocks(fromDate: today),
        builder: (context, stockSnap) => StreamBuilder<List<Product>>(
          stream: Repo.instance.products(),
          builder: (context, prodSnap) {
            final next = orderableDays(daysSnap.data ?? const [], DateTime.now()).firstOrNull;
            final total = next == null ? null : totalRemaining(next, stockSnap.data?[next.date]);
            final child = next == null || total == null
                ? const SizedBox(width: double.infinity)
                : _card(context, next, stockSnap.data?[next.date], prodSnap.data ?? const [], total);
            return AnimatedSize(
              duration: Motion.of(context, Motion.medio),
              curve: Motion.curva,
              alignment: Alignment.topCenter,
              child: child,
            );
          },
        ),
      ),
    );
  }

  Widget _card(BuildContext context, DeliveryDay day, DayStock? stock, List<Product> products, int total) {
    final groups = [
      for (final g in stockGroups(products))
        if (day.stock.containsKey(g.key)) g
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: PanCard(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Para el ${dayLabel(day.date)}',
                style: Theme.of(context).textTheme.bodySmall!.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            StockTotal(left: total),
            if (groups.length > 1) ...[
              const SizedBox(height: 4),
              for (final g in groups)
                StockMeter(
                  label: g.label,
                  detail: g.shared ? g.productNames : null,
                  left: remainingFor(day, stock, g.key) ?? 0,
                  limit: day.stock[g.key]!,
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProductCard extends StatelessWidget {
  final Product product;
  final Cart cart;
  const _ProductCard({required this.product, required this.cart});

  void _openDetail(BuildContext context) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ProductDetailPage(product: product, cart: cart)),
      );

  @override
  Widget build(BuildContext context) {
    final qty = cart.qtyOf(product.id);
    final theme = Theme.of(context);
    final soldOut = !product.available;
    return PanCard(
      padding: const EdgeInsets.all(10),
      onTap: () => _openDetail(context),
      child: Opacity(
        opacity: soldOut ? 0.6 : 1,
        child: Row(
          children: [
            ProductHero(product: product, size: 96),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(product.name, style: theme.textTheme.titleMedium),
                  if (product.description.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(product.description,
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                  ],
                  if (product.hasFlavors) CartFlavorLine(product: product, cart: cart),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(money(product.price),
                          style: theme.textTheme.titleLarge!.copyWith(color: Pan.caramelo, fontSize: 19)),
                      const Spacer(),
                      if (soldOut)
                        const _Tag('Agotado')
                      else if (product.hasFlavors)
                        FlavorCartButton(product: product, cart: cart)
                      else
                        QtyStepper(
                          qty: qty,
                          onAdd: () => cart.add(product),
                          onRemove: () => cart.remove(product),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  const _Tag(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: const Color(0xFFEDE6DC), borderRadius: BorderRadius.circular(12)),
        child: Text(text,
            style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF7D7064), fontSize: 12.5)),
      );
}

/// Botón de cantidad: un "+" de miel que se abre en [− 2 +] al agregar.
class QtyStepper extends StatelessWidget {
  final int qty;
  final VoidCallback onAdd;
  final VoidCallback onRemove;
  final double size;
  const QtyStepper(
      {super.key, required this.qty, required this.onAdd, required this.onRemove, this.size = 38});

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.medio);
    Widget round(IconData icon, VoidCallback onTap, {required bool filled, required String tip}) => Tooltip(
          message: tip,
          child: Pressable(
            onTap: onTap,
            haptic: true,
            scale: 0.88,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: filled ? Pan.gradienteMiel : null,
                color: filled ? null : Pan.papel,
                boxShadow: filled
                    ? const [BoxShadow(color: Color(0x40E8960F), blurRadius: 8, offset: Offset(0, 3))]
                    : null,
              ),
              child: Icon(icon, size: size * 0.55, color: Pan.cacao),
            ),
          ),
        );
    return AnimatedContainer(
      duration: d,
      curve: Motion.curva,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: qty > 0 ? Pan.mielClara : Colors.transparent,
        borderRadius: BorderRadius.circular(size),
      ),
      // El "+" se queda fijo a la derecha mientras se abre: se puede tocar rápido varias veces.
      child: AnimatedSize(
        duration: d,
        curve: Motion.curva,
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (qty > 0) ...[
              round(Icons.remove_rounded, onRemove, filled: false, tip: 'Quitar uno'),
              SizedBox(
                width: 30,
                child: AnimatedCount(
                  '$qty',
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: Pan.tostado),
                ),
              ),
            ],
            round(Icons.add_rounded, onAdd, filled: true, tip: 'Agregar uno'),
          ],
        ),
      ),
    );
  }
}
