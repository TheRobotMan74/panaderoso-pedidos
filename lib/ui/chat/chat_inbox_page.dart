import 'package:material_ui/material_ui.dart';

import '../../logic/chat.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../owner/block_customer.dart' show BlockedBadge;
import '../theme.dart';
import '../widgets.dart';
import 'chat_page.dart';

/// Bandeja del dueño: todas las conversaciones con clientes, la más reciente arriba.
class ChatInboxPage extends StatefulWidget {
  const ChatInboxPage({super.key});

  @override
  State<ChatInboxPage> createState() => _ChatInboxPageState();
}

class _ChatInboxPageState extends State<ChatInboxPage> {
  late final _chats = Repo.instance.allChats();
  String _query = '';

  Future<void> _newChat() async {
    final picked = await showModalBottomSheet<AppUser>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PickCustomerSheet(),
    );
    if (picked == null || !mounted) return;
    await openOwnerChat(context, picked.uid, name: picked.name, phone: picked.phone);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chat con clientes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newChat,
        icon: const Icon(Icons.edit_rounded),
        label: const Text('Escribir a un cliente'),
      ),
      body: StreamBuilder<List<ChatThread>>(
        stream: _chats,
        builder: (context, snap) {
          if (snap.hasError) {
            return const EmptyState(
              title: 'No se pudieron abrir los mensajes',
              message: 'Revisa tu internet y vuelve a entrar.',
            );
          }
          if (!snap.hasData) return const SkeletonList(count: 4);
          return ChatInboxView(
            threads: snap.data!,
            now: DateTime.now(),
            query: _query,
            onQuery: (q) => setState(() => _query = q),
            onOpen: (t) => openOwnerChat(context, t.customerId, name: t.customerName, phone: t.phone),
          );
        },
      ),
    );
  }
}

/// La lista de la bandeja (sin Firebase, para poder probarla).
class ChatInboxView extends StatelessWidget {
  final List<ChatThread> threads;
  final DateTime now;
  final String query;
  final ValueChanged<String>? onQuery;
  final ValueChanged<ChatThread> onOpen;
  const ChatInboxView({
    super.key,
    required this.threads,
    required this.now,
    required this.onOpen,
    this.query = '',
    this.onQuery,
  });

  /// Con más de estas conversaciones sale el buscador.
  static const searchFrom = 6;

  @override
  Widget build(BuildContext context) {
    final all = sortedChats(threads);
    if (all.isEmpty) {
      return const EmptyState(
        title: 'Todavía no te escriben',
        message: 'Cuando un cliente te mande mensaje desde su app, sale aquí y te llega un aviso. '
            'También puedes escribirle tú a quien quieras.',
      );
    }
    final shown = all.where((t) => chatMatches(t, query)).toList();
    final unread = chatsWithUnread(all);
    return ReadableList(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      builder: (context, pad) => ListView(
        padding: pad,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Text(
              unread == 0
                  ? 'Ya leíste todo 🐻'
                  : (unread == 1 ? '1 cliente te escribió' : '$unread clientes te escribieron'),
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                    color: unread == 0 ? Pan.canela : Pan.caramelo,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          if (all.length > searchFrom && onQuery != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TextField(
                onChanged: onQuery,
                decoration: const InputDecoration(
                  hintText: 'Buscar por nombre o teléfono',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
          if (shown.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Nadie con ese nombre.', textAlign: TextAlign.center),
            ),
          for (final t in shown) ChatInboxTile(thread: t, now: now, onTap: () => onOpen(t)),
        ],
      ),
    );
  }
}

class ChatInboxTile extends StatelessWidget {
  final ChatThread thread;
  final DateTime now;
  final VoidCallback onTap;
  const ChatInboxTile({super.key, required this.thread, required this.now, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final n = thread.unreadOwner;
    final at = thread.lastAt;
    final name = thread.customerName.isEmpty ? 'Cliente' : thread.customerName;
    return PanCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      child: Row(
        children: [
          ChatAvatar(name: name, size: 48, bright: n > 0),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(name,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                    ),
                    if (thread.blocked) ...[const SizedBox(width: 6), const BlockedBadge()],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  chatPreview(thread, forOwner: true),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium!.copyWith(
                    color: n > 0 ? Pan.cacao : Pan.canela,
                    fontWeight: n > 0 ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (at != null)
                Text(
                  chatListTime(at, now),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: n > 0 ? Pan.caramelo : Pan.canela,
                  ),
                ),
              const SizedBox(height: 6),
              if (n > 0)
                Container(
                  constraints: const BoxConstraints(minWidth: 24),
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: BoxDecoration(color: Pan.caramelo, borderRadius: BorderRadius.circular(12)),
                  alignment: Alignment.center,
                  child: Text('$n',
                      style:
                          const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5)),
                )
              else
                const SizedBox(height: 24),
            ],
          ),
        ],
      ),
    );
  }
}

/// Elegir a qué cliente escribirle (para empezar una conversación).
class _PickCustomerSheet extends StatefulWidget {
  const _PickCustomerSheet();

  @override
  State<_PickCustomerSheet> createState() => _PickCustomerSheetState();
}

class _PickCustomerSheetState extends State<_PickCustomerSheet> {
  late final _customers = Repo.instance.customers();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.75;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('¿A quién le escribes?', style: Theme.of(context).textTheme.headlineSmall),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                autofocus: false,
                onChanged: (q) => setState(() => _query = q),
                decoration: const InputDecoration(
                  hintText: 'Buscar por nombre o teléfono',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
            Expanded(
              child: StreamBuilder<List<AppUser>>(
                stream: _customers,
                builder: (context, snap) {
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                  final list = [
                    for (final u in snap.data!)
                      if (u.name.isNotEmpty &&
                          chatMatches(
                              ChatThread(customerId: u.uid, customerName: u.name, phone: u.phone), _query))
                        u,
                  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
                  if (list.isEmpty) {
                    return const Center(child: Text('Nadie con ese nombre.'));
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final u = list[i];
                      return ListTile(
                        leading: ChatAvatar(name: u.name, size: 40, bright: false),
                        title: Text(u.name),
                        subtitle: u.phone.isEmpty ? null : Text(u.phone),
                        onTap: () => Navigator.pop(context, u),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
