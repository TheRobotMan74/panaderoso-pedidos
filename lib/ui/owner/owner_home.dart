import 'package:material_ui/material_ui.dart';

import '../../logic/chat.dart';
import '../../logic/day_requests.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../chat/chat_inbox_page.dart';
import '../chat/chat_page.dart';
import '../market/market_banner.dart';
import '../market/market_owner_page.dart';
import '../theme.dart';
import '../widgets.dart';
import 'calendar_page.dart';
import 'delivery_banner.dart';
import 'demand_page.dart';
import 'feedback_page.dart';
import 'customers_page.dart';
import 'money_page.dart';
import 'orders_page.dart';
import 'send_message_page.dart';
import 'settings_page.dart';
import '../../services/push.dart';

/// Pantallas del dueño: pedidos en vivo, demanda, calendario, dinero y ajustes
/// (los productos se cambian desde Ajustes).
class OwnerHome extends StatefulWidget {
  final AppUser user;
  const OwnerHome({super.key, required this.user});

  @override
  State<OwnerHome> createState() => _OwnerHomeState();
}

class _OwnerHomeState extends State<OwnerHome> {
  int _tab = 0;
  late final _newFeedback = unseenFeedbackCount();
  late final _newDayRequests = Repo.instance
      .allDayRequests()
      .map((l) => unseenRequests(l, DateTime.now()))
      .handleError((_) {})
      .asBroadcastStream();

  /// Para el puntito verde del ícono del mercadito mientras está abierto.
  late final _marketOpen =
      Repo.instance.openMarket().map((m) => m != null).handleError((_) {}).asBroadcastStream();

  /// Cuántos clientes escribieron y no has leído (el numerito del chat).
  late final _unreadChats =
      Repo.instance.allChats().map(chatsWithUnread).handleError((_) {}).asBroadcastStream();

  final _contentKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Tocar el aviso de "mensaje de un cliente" abre esa conversación.
    Push.onChatTap = _openChatFromPush;
  }

  void _openChatFromPush(String customerId) {
    if (mounted) openOwnerChat(context, customerId);
  }

  @override
  void dispose() {
    if (Push.onChatTap == _openChatFromPush) Push.onChatTap = null;
    super.dispose();
  }

  static const _titles = ['Pedidos', 'Demanda', 'Días de entrega', 'Dinero', 'Ajustes'];

  @override
  Widget build(BuildContext context) {
    // En la compu (pantalla ancha) las secciones van en una barra a la izquierda.
    final wide = Ancho.barra(context);
    final dests = <({Widget icon, Widget selectedIcon, String label})>[
      (
        icon: const Icon(Icons.receipt_long_outlined),
        selectedIcon: const Icon(Icons.receipt_long),
        label: 'Pedidos'
      ),
      (icon: const Icon(Icons.insights_outlined), selectedIcon: const Icon(Icons.insights), label: 'Demanda'),
      // Numerito cuando hay clientes nuevos sugiriendo días.
      (
        icon: _DaysIcon(stream: _newDayRequests, selected: false),
        selectedIcon: _DaysIcon(stream: _newDayRequests, selected: true),
        label: 'Días',
      ),
      (
        icon: const Icon(Icons.account_balance_wallet_outlined),
        selectedIcon: const Icon(Icons.account_balance_wallet),
        label: 'Dinero',
      ),
      (icon: const Icon(Icons.settings_outlined), selectedIcon: const Icon(Icons.settings), label: 'Ajustes'),
    ];
    // La GlobalKey "muda" el contenido entre los dos acomodos sin volver a empezar
    // (girar la tablet o desdoblar el celular no te saca de donde ibas).
    final content = KeyedSubtree(
      key: _contentKey,
      child: FadeThroughSwitcher(
        child: KeyedSubtree(
          key: ValueKey(_tab),
          child: switch (_tab) {
            0 => const Column(
                children: [MarketBanner(), DeliveryBanner(), Expanded(child: OrdersPage())],
              ),
            1 => const DemandPage(),
            2 => const CalendarPage(),
            3 => const MoneyPage(),
            _ => const SettingsPage(),
          },
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Row(
          children: [
            const BearLogo(size: 38),
            const SizedBox(width: 12),
            Expanded(
              // Con tantos íconos arriba, un título largo se achica en vez de cortarse.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedCount(
                  _titles[_tab],
                  style: Theme.of(context).appBarTheme.titleTextStyle,
                  alignment: Alignment.centerLeft,
                ),
              ),
            ),
          ],
        ),
        actions: [
          StreamBuilder<bool>(
            stream: _marketOpen,
            builder: (context, snap) => IconButton(
              tooltip: 'Mercadito',
              icon: Badge(
                isLabelVisible: snap.data ?? false,
                smallSize: 9,
                backgroundColor: Pan.salvia,
                child: const Icon(Icons.shopping_bag_rounded),
              ),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const MarketOwnerPage())),
            ),
          ),
          StreamBuilder<int>(
            stream: _newFeedback,
            builder: (context, snap) {
              final n = snap.data ?? 0;
              return IconButton(
                tooltip: 'Reseñas e ideas de clientes',
                icon: Badge(
                  isLabelVisible: n > 0,
                  label: Text('$n'),
                  child: const Icon(Icons.reviews_rounded),
                ),
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const FeedbackPage())),
              );
            },
          ),
          IconButton(
            tooltip: 'Clientes',
            icon: const Icon(Icons.person_outline_rounded),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CustomersPage())),
          ),
          IconButton(
            tooltip: 'Mandar mensaje a clientes',
            icon: const Icon(Icons.chat_rounded),
            onPressed: () =>
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SendMessagePage())),
          ),
          // Chat con clientes (conversaciones de uno a uno). "Cerrar sesión" está
          // al final de Ajustes, para que quepan los íconos en el celular.
          StreamBuilder<int>(
            stream: _unreadChats,
            builder: (context, snap) {
              final n = snap.data ?? 0;
              return IconButton(
                tooltip: 'Chat con clientes',
                icon: Badge(
                  isLabelVisible: n > 0,
                  label: Text('$n'),
                  child: const Icon(Icons.forum_rounded),
                ),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const ChatInboxPage())),
              );
            },
          ),
          const SizedBox(width: 4),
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
                    for (final d in dests)
                      NavigationRailDestination(
                          icon: d.icon, selectedIcon: d.selectedIcon, label: Text(d.label)),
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
                for (final d in dests)
                  NavigationDestination(icon: d.icon, selectedIcon: d.selectedIcon, label: d.label),
              ],
            ),
    );
  }
}

class _DaysIcon extends StatelessWidget {
  final Stream<int> stream;
  final bool selected;
  const _DaysIcon({required this.stream, required this.selected});

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
        stream: stream,
        builder: (context, snap) {
          final n = snap.data ?? 0;
          return Badge(
            isLabelVisible: n > 0,
            label: Text('$n'),
            child: Icon(selected ? Icons.calendar_month : Icons.calendar_month_outlined),
          );
        },
      );
}
