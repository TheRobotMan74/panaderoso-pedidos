import 'package:material_ui/material_ui.dart';

import '../../logic/day_requests.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../../services/repo.dart';
import '../chat/chat_page.dart';
import '../format.dart';
import '../product_image.dart';
import '../theme.dart';
import '../widgets.dart';

/// Días que piden los clientes: cuántos quieren cada día, a qué hora, dónde y
/// qué pan, para decidir qué días abrir. [onOpenDay] abre la hoja de "Abrir días"
/// ya con ese día y ese horario.
class DayRequestsPage extends StatefulWidget {
  final void Function(BuildContext context, RequestedDay day) onOpenDay;
  const DayRequestsPage({super.key, required this.onOpenDay});

  @override
  State<DayRequestsPage> createState() => _DayRequestsPageState();
}

class _DayRequestsPageState extends State<DayRequestsPage> {
  late final _requests = Repo.instance.allDayRequests();
  late final _days = Repo.instance.deliveryDays(fromDate: dateKey(DateTime.now()));
  late final _dismissed = Repo.instance.dismissedRequestDays();
  late final _hidden = Repo.instance.hiddenRequestDays();

  /// Para ver quién ya hizo su pedido en los días que abriste.
  late final _orders = Repo.instance.ordersFrom(dateKey(DateTime.now()));

  /// Las que eran nuevas al abrir la pantalla siguen con su etiqueta "Nueva".
  final _newIds = <String>{};

  /// Lo que acabas de quitar o regresar aquí, para que se vea al momento sin
  /// esperar a Firestore (al deslizar, la tarjeta se tiene que ir ya). null = se muestra.
  final _hiddenChanges = <String, DateTime?>{};

  void _markSeen(List<DayRequest> list) {
    final ids = [
      for (final r in list)
        if (!r.seen && !_newIds.contains(r.id)) r.id,
    ];
    if (ids.isEmpty) return;
    _newIds.addAll(ids);
    Repo.instance.markDayRequests(ids, seen: true).catchError((_) {});
  }

  /// Quita [g] de la lista (se va a "Ya atendidos") y de paso de la tarjeta
  /// amarilla de "Días de entrega". No se borra nada. Abajo sale "Deshacer".
  void _hide(RequestedDay g, Map<String, DateTime> hidden, Map<String, DateTime> dismissed) {
    final now = DateTime.now();
    final hide = dismissChanges([g], hidden, now);
    final dismiss = isDismissed(g, dismissed) ? <String, DateTime?>{} : {g.date: dismissUntil(g, now)};
    setState(() => _hiddenChanges.addAll(hide));
    Repo.instance.setHiddenRequestDays(hide, dismissed: dismiss).catchError((_) {});
    final unseen = [
      for (final r in g.requests)
        if (!r.seen) r.id,
    ];
    if (unseen.isNotEmpty) Repo.instance.markDayRequests(unseen, seen: true).catchError((_) {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Listo, quitaste el ${dayLabel(g.date)}. Queda abajo en "Ya atendidos"; '
            'si alguien más lo pide, vuelve a salir.'),
        action: SnackBarAction(
          label: 'Deshacer',
          onPressed: () {
            final undo = {g.date: hidden[g.date]};
            if (mounted) setState(() => _hiddenChanges.addAll(undo));
            Repo.instance.setHiddenRequestDays(undo,
                dismissed: {for (final d in dismiss.keys) d: dismissed[d]}).catchError((_) {});
          },
        ),
      ));
  }

  /// Regresa a la lista un día que quitaste a mano.
  void _restore(RequestedDay g) {
    setState(() => _hiddenChanges[g.date] = null);
    Repo.instance.setHiddenRequestDays({g.date: null}).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Días que piden')),
      body: StreamBuilder<List<DayRequest>>(
        stream: _requests,
        builder: (context, snap) => StreamBuilder<List<DeliveryDay>>(
          stream: _days,
          builder: (context, daysSnap) => StreamBuilder<Map<String, DateTime>>(
            stream: _dismissed,
            builder: (context, dismissedSnap) => StreamBuilder<Map<String, DateTime>>(
              stream: _hidden,
              builder: (context, hiddenSnap) => StreamBuilder<List<BakeryOrder>>(
                stream: _orders,
                builder: (context, ordersSnap) {
                  if (snap.hasError) {
                    return EmptyState(title: 'No cargaron las sugerencias', message: '${snap.error}');
                  }
                  bool ready(AsyncSnapshot<Object?> s) => s.hasData || s.hasError;
                  // Hasta saber qué días abriste y quién ya pidió, para que no
                  // salga un día ya atendido y luego se vaya.
                  if (!snap.hasData || !ready(daysSnap) || !ready(ordersSnap) || !ready(hiddenSnap)) {
                    return const SkeletonList(count: 3);
                  }
                  final now = DateTime.now();
                  final groups = groupRequests(snap.data!, now);
                  WidgetsBinding.instance
                      .addPostFrameCallback((_) => _markSeen([for (final g in groups) ...g.requests]));
                  if (groups.isEmpty) {
                    return const EmptyState(
                      title: 'Nadie ha sugerido días',
                      message: 'Cuando un cliente no encuentre un día que le acomode, '
                          'aquí vas a ver qué día y a qué hora le gustaría su pan.',
                    );
                  }
                  final days = daysSnap.data ?? const <DeliveryDay>[];
                  final dismissed = dismissedSnap.data ?? const <String, DateTime>{};
                  final hidden = {...?hiddenSnap.data};
                  for (final e in _hiddenChanges.entries) {
                    if (e.value == null) {
                      hidden.remove(e.key);
                    } else {
                      hidden[e.key] = e.value!;
                    }
                  }
                  return DayRequestsList(
                    groups: groups,
                    days: days,
                    orders: ordersSnap.data,
                    dismissed: dismissed,
                    hidden: hidden,
                    now: now,
                    newIds: _newIds,
                    onOpen: (g) => widget.onOpenDay(context, g),
                    onDismiss: (g) => dismissRequestedDays(context, [g], dismissed),
                    onRestoreDismissed: (g) =>
                        Repo.instance.setDismissedRequestDays({g.date: null}).catchError((_) {}),
                    onHide: (g) => _hide(g, hidden, dismissed),
                    onRestoreHidden: _restore,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// La lista de "Días que piden": arriba los días con algo que hacer (cada uno
/// se quita con la ✕ o deslizándolo) y abajo, plegados, los "Ya atendidos".
class DayRequestsList extends StatelessWidget {
  final List<RequestedDay> groups;
  final List<DeliveryDay> days;

  /// Pedidos de hoy en adelante (null = no cargaron: nadie cuenta como que ya pidió).
  final List<BakeryOrder>? orders;
  final Map<String, DateTime> dismissed;
  final Map<String, DateTime> hidden;
  final DateTime now;
  final Set<String> newIds;
  final void Function(RequestedDay) onOpen;
  final void Function(RequestedDay) onDismiss;
  final void Function(RequestedDay) onRestoreDismissed;
  final void Function(RequestedDay) onHide;
  final void Function(RequestedDay) onRestoreHidden;
  const DayRequestsList({
    super.key,
    required this.groups,
    required this.days,
    required this.orders,
    required this.dismissed,
    required this.hidden,
    required this.now,
    required this.onOpen,
    required this.onDismiss,
    required this.onRestoreDismissed,
    required this.onHide,
    required this.onRestoreHidden,
    this.newIds = const {},
  });

  @override
  Widget build(BuildContext context) {
    final (open, done) = splitDoneRequests(groups, days, orders, hidden);
    final most = open.isEmpty ? 0 : open.map((x) => x.customers).reduce((a, b) => a > b ? a : b);
    final people = {
      for (final g in open)
        for (final r in g.requests) r.customerId
    }.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        if (open.isEmpty)
          const _AllDone()
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Text(
              '$people ${people == 1 ? 'cliente sugirió' : 'clientes sugirieron'} '
              '${open.length} ${open.length == 1 ? 'día' : 'días'}. '
              'Los más pedidos tienen la barra más llena. '
              'Para quitar uno de la lista, deslízalo o toca la ✕.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        for (final (i, g) in open.indexed)
          Dismissible(
            key: ValueKey('dia-que-piden-${g.date}'),
            onDismissed: (_) => onHide(g),
            child: FadeSlideIn(
              index: i + 1,
              child: RequestedDayCard(
                day: g,
                most: most,
                status: requestStatus(g, days, now),
                ordered: orders == null ? null : customersWhoOrdered(g.date, orders!),
                dismissed: isDismissed(g, dismissed),
                newIds: newIds,
                onOpen: () => onOpen(g),
                onDismiss: () => onDismiss(g),
                onRestore: () => onRestoreDismissed(g),
                onHide: () => onHide(g),
              ),
            ),
          ),
        if (done.isNotEmpty) DoneRequestDays(done: done, onRestore: onRestoreHidden),
      ],
    );
  }
}

/// Arriba, cuando ya no queda nada que hacer.
class _AllDone extends StatelessWidget {
  const _AllDone();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      color: Pan.salviaClara,
      child: Row(
        children: [
          const Text('✅', style: TextStyle(fontSize: 28)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Todo atendido', style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  'No hay días pendientes. Cuando un cliente sugiera otro día, sale aquí.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Abajo, plegado: los días con los que ya no hay nada que hacer (todos ya
/// pidieron, ya repartiste o los quitaste). No se borra nada; los que quitaste
/// a mano se pueden regresar.
class DoneRequestDays extends StatelessWidget {
  final List<(RequestedDay, RequestDoneReason)> done;
  final void Function(RequestedDay day) onRestore;
  const DoneRequestDays({super.key, required this.done, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 4),
          childrenPadding: const EdgeInsets.only(bottom: 8),
          backgroundColor: Colors.transparent,
          collapsedBackgroundColor: Colors.transparent,
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text('Ya atendidos (${done.length})',
              style: theme.textTheme.titleSmall!.copyWith(color: Pan.canela)),
          subtitle: Text('Ya no hay nada que hacer con estos días. No se borra nada.',
              style: theme.textTheme.bodySmall),
          children: [
            for (final (g, why) in done)
              // Sin sombra: plegado, la sombra se vería cortada (y así se ve "archivado").
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                decoration: BoxDecoration(color: Pan.harina, borderRadius: BorderRadius.circular(Pan.radio)),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(capitalize(dayLabel(g.date)), style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          Text(
                            '🙋 ${g.customers} ${g.customers == 1 ? 'cliente' : 'clientes'}'
                            '${g.totalPieces > 0 ? ' · ${g.totalPieces} ${g.totalPieces == 1 ? 'pieza' : 'piezas'}' : ''}'
                            ' · ${g.requests.map((r) => r.customerName.isEmpty ? 'Cliente' : r.customerName).join(', ')}',
                            style: theme.textTheme.bodySmall,
                          ),
                          Text(
                            doneReasonText(why, g.customers),
                            style: theme.textTheme.bodySmall!.copyWith(
                              fontWeight: FontWeight.w700,
                              color: why == RequestDoneReason.loQuitaste ? Pan.canela : Pan.salvia,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (why == RequestDoneReason.loQuitaste)
                      TextButton(onPressed: () => onRestore(g), child: const Text('Regresar')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Quita [days] de la tarjeta amarilla de "Días de entrega" (si no los vas a
/// abrir o no les vas a avisar) y los marca vistos. Abajo sale "Deshacer".
/// [onChange] es para que quien llama los esconda en ese momento.
void dismissRequestedDays(
  BuildContext context,
  List<RequestedDay> days,
  Map<String, DateTime> current, {
  void Function(Map<String, DateTime?> changes)? onChange,
}) {
  if (days.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final changes = dismissChanges(days, current, DateTime.now());
  onChange?.call(changes);
  Repo.instance.setDismissedRequestDays(changes).catchError((_) {});
  final unseen = [
    for (final g in days)
      for (final r in g.requests)
        if (!r.seen) r.id,
  ];
  if (unseen.isNotEmpty) Repo.instance.markDayRequests(unseen, seen: true).catchError((_) {});
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(days.length == 1
          ? 'Listo, ya no te sale arriba el ${dayLabel(days.first.date)}. '
              'Si alguien más lo pide, vuelve a salir.'
          : 'Listo, ya no te salen arriba. Si alguien más pide un día, vuelve a salir.'),
      action: SnackBarAction(
        label: 'Deshacer',
        onPressed: () {
          final undo = {for (final g in days) g.date: current[g.date]};
          onChange?.call(undo);
          Repo.instance.setDismissedRequestDays(undo).catchError((_) {});
        },
      ),
    ));
}

/// Un día que piden: "Viernes 28 · 4 clientes", las horas, dónde, qué pan, y quiénes.
class RequestedDayCard extends StatelessWidget {
  final RequestedDay day;

  /// El día con más clientes (para la barra).
  final int most;

  /// Si ya lo abriste y si ya les avisaste.
  final RequestStatus status;

  /// Quiénes ya hicieron su pedido para ese día (null = todavía no se sabe).
  /// Una sugerencia no es pedido: al avisarles, cada quien pide desde su app.
  final Set<String>? ordered;

  /// Lo quitaste de la tarjeta amarilla de "Días de entrega".
  final bool dismissed;
  final Set<String> newIds;
  final VoidCallback onOpen;
  final VoidCallback? onDismiss;
  final VoidCallback? onRestore;

  /// La ✕: quitarlo de la lista de "Días que piden" (se va a "Ya atendidos").
  final VoidCallback? onHide;
  const RequestedDayCard({
    super.key,
    required this.day,
    required this.most,
    required this.onOpen,
    this.status = RequestStatus.porAbrir,
    this.ordered,
    this.dismissed = false,
    this.newIds = const {},
    this.onDismiss,
    this.onRestore,
    this.onHide,
  });

  Future<void> _notify(BuildContext context) async {
    final m = ScaffoldMessenger.of(context);
    final sent = await notifyRequesters(context, [day.date], day.pending);
    if (sent != null) m.showSnackBar(SnackBar(content: Text(sent)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final g = day;
    final isNew = g.requests.any((r) => !r.seen || newIds.contains(r.id));
    final pending = g.pending.length;
    // Ya abierto: quién ya pidió y quién falta.
    final ordered = status == RequestStatus.porAbrir ? null : this.ordered;
    final missing = [
      if (ordered != null)
        for (final r in g.requests)
          if (!ordered.contains(r.customerId)) r.customerName.isEmpty ? 'Cliente' : r.customerName,
    ];
    return PanCard(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(capitalize(dayLabel(g.date)), style: theme.textTheme.titleMedium)),
              if (isNew) const _Pill('Nueva', Pan.miel, Pan.cacao),
              if (status != RequestStatus.porAbrir) ...[
                const SizedBox(width: 6),
                const _Pill('Abierto', Pan.salviaClara, Color(0xFF3D5A31)),
              ] else if (dismissed) ...[
                const SizedBox(width: 6),
                const _Pill('No lo abrirás', Pan.harina, Pan.canela),
              ],
              if (onHide != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: IconButton(
                    tooltip: 'Quitar de la lista',
                    visualDensity: VisualDensity.compact,
                    color: Pan.canela,
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: onHide,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text('🙋 ${g.customers} ${g.customers == 1 ? 'cliente' : 'clientes'}',
                  style: theme.textTheme.titleSmall!.copyWith(color: Pan.caramelo)),
              if (g.totalPieces > 0)
                Text('  ·  ${g.totalPieces} ${g.totalPieces == 1 ? 'pieza' : 'piezas'}',
                    style: theme.textTheme.titleSmall!.copyWith(color: Pan.canela)),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: most == 0 ? 0 : g.customers / most,
              minHeight: 8,
              color: Pan.miel,
              backgroundColor: Pan.harina,
            ),
          ),
          const SizedBox(height: 12),
          for (final (b, n) in g.bands)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  SizedBox(
                    width: 150,
                    child: Text('${b.name} ',
                        style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  Expanded(child: Text(b.hours, style: theme.textTheme.bodySmall)),
                  Text('$n', style: theme.textTheme.titleSmall),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final (place, n) in g.places)
                _Chip(place.isEmpty ? '🏠 A domicilio · $n' : '📍 $place · $n'),
              for (final (name, n) in g.pieces) _Chip('${productArt(name).$1} $n $name'),
            ],
          ),
          Theme(
            data: theme.copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              title:
                  Text('Quiénes', style: theme.textTheme.bodyMedium!.copyWith(fontWeight: FontWeight.w700)),
              children: [
                for (final r in g.requests)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(r.notified ? '✅' : '•', style: const TextStyle(fontSize: 15)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.customerName.isEmpty ? 'Cliente' : r.customerName,
                                  style: theme.textTheme.titleSmall),
                              Text(requestSummary(r), style: theme.textTheme.bodySmall),
                              if (r.items.isNotEmpty)
                                Text(r.items.entries.map((e) => '${e.value} ${e.key}').join(', '),
                                    style: theme.textTheme.bodySmall),
                              if (r.note.isNotEmpty)
                                Text('“${r.note}”',
                                    style: theme.textTheme.bodySmall!.copyWith(fontStyle: FontStyle.italic)),
                              if (ordered != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    ordered.contains(r.customerId)
                                        ? '🛍️ Ya hizo su pedido'
                                        : '⏳ Todavía no hace su pedido',
                                    style: theme.textTheme.bodySmall!.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: ordered.contains(r.customerId) ? Pan.salvia : Pan.caramelo,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (ordered != null && !ordered.contains(r.customerId))
                          IconButton(
                            tooltip: 'Escribirle',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
                            onPressed: () => openOwnerChat(context, r.customerId, name: r.customerName),
                          ),
                        IconButton(
                          tooltip: 'Borrar',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline_rounded, size: 20),
                          onPressed: () => Repo.instance.deleteDayRequest(r.id).catchError((_) {}),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          switch (status) {
            RequestStatus.porAbrir => Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onOpen,
                    icon: const Icon(Icons.event_available_rounded),
                    label: const Text('Abrir este día'),
                  ),
                  if (!dismissed && onDismiss != null)
                    TextButton(onPressed: onDismiss, child: const Text('No lo voy a abrir')),
                ],
              ),
            RequestStatus.faltaAvisar => Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _notify(context),
                    icon: const Icon(Icons.notifications_active_rounded),
                    label: Text('Avisarles que ya está abierto ($pending)'),
                  ),
                  if (!dismissed && onDismiss != null)
                    TextButton(onPressed: onDismiss, child: const Text('No les voy a avisar')),
                ],
              ),
            RequestStatus.atendido => Text(
                pending == 0 ? '✅ Ya les avisaste.' : '✅ Ya abriste este día.',
                style: theme.textTheme.bodySmall!.copyWith(color: Pan.salvia),
              ),
          },
          // Una sugerencia no es pedido: quién falta de pedir, sin abrir "Quiénes".
          if (ordered != null && g.customers > 0) ...[
            const SizedBox(height: 4),
            Text(
              missing.isEmpty
                  ? (g.customers == 1 ? '🛍️ Ya hizo su pedido.' : '🛍️ Todos ya hicieron su pedido.')
                  : '⏳ Todavía no ${missing.length == 1 ? 'pide' : 'piden'}'
                      '${g.customers == 1 ? '' : ' (${missing.length} de ${g.customers})'}: ${missing.join(', ')}. '
                      'La sugerencia no es pedido: cada quien lo confirma en su app.',
              style: theme.textTheme.bodySmall!.copyWith(
                fontWeight: FontWeight.w700,
                color: missing.isEmpty ? Pan.salvia : Pan.caramelo,
              ),
            ),
          ],
          if (dismissed && status != RequestStatus.atendido) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text('Ya no te sale arriba en Días de entrega.', style: theme.textTheme.bodySmall),
                ),
                if (onRestore != null)
                  TextButton(onPressed: onRestore, child: const Text('Volver a mostrar')),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Pregunta si se les avisa a quienes pidieron estos días y les manda el aviso.
/// Regresa el texto para el aviso de abajo (null si dijo que no).
Future<String?> notifyRequesters(BuildContext context, List<String> dates, List<DayRequest> requests) async {
  if (requests.isEmpty) return null;
  final people = {for (final r in requests) r.customerId}.length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(people == 1
          ? '1 cliente pidió ${dates.length == 1 ? 'este día' : 'estos días'}'
          : '$people clientes pidieron ${dates.length == 1 ? 'este día' : 'estos días'}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('¿Les mando un aviso? Les va a llegar así:'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Pan.crema, borderRadius: BorderRadius.circular(14)),
            child: Text(openedDayMessage(dayLabel(requests.first.date))),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ahora no')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Avisarles')),
      ],
    ),
  );
  if (ok != true) return null;
  var sent = 0, off = 0;
  try {
    // Un mensaje por día, cada uno con su fecha.
    final byDate = <String, List<DayRequest>>{};
    for (final r in requests) {
      byDate.putIfAbsent(r.date, () => []).add(r);
    }
    for (final e in byDate.entries) {
      final (s, o) = await Repo.instance.sendOwnerMessage(
        openedDayMessage(dayLabel(e.key)),
        customerIds: [for (final r in e.value) r.customerId],
      );
      sent += s;
      off += o;
      await Repo.instance.markDayRequests([for (final r in e.value) r.id], notified: true, seen: true);
    }
  } catch (e) {
    return 'No se pudo mandar el aviso: $e';
  }
  return off == 0
      ? 'Listo, les llegó el aviso a $sent.'
      : 'Les llegó a $sent. $off ${off == 1 ? 'no tiene' : 'no tienen'} avisos prendidos '
          '(cuando abran la app lo ven en "Lo que has sugerido").';
}

class _Pill extends StatelessWidget {
  final String text;
  final Color bg;
  final Color fg;
  const _Pill(this.text, this.bg, this.fg);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, color: fg)),
      );
}

class _Chip extends StatelessWidget {
  final String text;
  const _Chip(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: Pan.crema, borderRadius: BorderRadius.circular(12)),
        child: Text(text,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Pan.tostado)),
      );
}

/// Arriba de "Días de entrega": "4 clientes piden días → Ver". Solo sale
/// mientras hay algo que hacer (abrir el día o avisarles). Se quita sola en
/// cuanto les avisas, o con la ✕ (o deslizándola) si no piensas abrir esos días.
/// Si ya no hay pendientes pero sí sugerencias, queda un renglón chiquito para
/// entrar a verlas.
class DayRequestsBanner extends StatefulWidget {
  /// Los repartos de hoy en adelante (para saber qué días ya abriste).
  final List<DeliveryDay> days;
  final void Function(BuildContext context, RequestedDay day) onOpenDay;
  const DayRequestsBanner({super.key, required this.days, required this.onOpenDay});

  @override
  State<DayRequestsBanner> createState() => _DayRequestsBannerState();
}

class _DayRequestsBannerState extends State<DayRequestsBanner> {
  late final _requests = Repo.instance.allDayRequests();
  late final _dismissed = Repo.instance.dismissedRequestDays();
  late final _hidden = Repo.instance.hiddenRequestDays();

  /// Para no pedirte avisar ni mostrar días en los que todos ya pidieron.
  late final _orders = Repo.instance.ordersFrom(dateKey(DateTime.now()));

  /// Lo que acabas de quitar o volver a mostrar aquí, para que se vea al
  /// momento sin esperar a que regrese de Firestore (null = se muestra).
  final _changes = <String, DateTime?>{};

  void _openPage(BuildContext context) => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => DayRequestsPage(onOpenDay: widget.onOpenDay)),
      );

  @override
  Widget build(BuildContext context) => StreamBuilder<List<DayRequest>>(
        stream: _requests,
        builder: (context, snap) => StreamBuilder<Map<String, DateTime>>(
          stream: _dismissed,
          builder: (context, dismissedSnap) => StreamBuilder<Map<String, DateTime>>(
            stream: _hidden,
            builder: (context, hiddenSnap) => StreamBuilder<List<BakeryOrder>>(
              stream: _orders,
              builder: (context, ordersSnap) => _build(context, snap, dismissedSnap, hiddenSnap, ordersSnap),
            ),
          ),
        ),
      );

  Widget _build(
    BuildContext context,
    AsyncSnapshot<List<DayRequest>> snap,
    AsyncSnapshot<Map<String, DateTime>> dismissedSnap,
    AsyncSnapshot<Map<String, DateTime>> hiddenSnap,
    AsyncSnapshot<List<BakeryOrder>> ordersSnap,
  ) {
    final now = DateTime.now();
    final dismissed = {...?dismissedSnap.data};
    for (final e in _changes.entries) {
      if (e.value == null) {
        dismissed.remove(e.key);
      } else {
        dismissed[e.key] = e.value!;
      }
    }
    final groups = groupRequests(snap.data ?? const [], now);
    final todo = needingAttention(groups, widget.days, dismissed, now, orders: ordersSnap.data);
    // Si todo ya está atendido (o lo quitaste), ya no sale ni el renglón.
    final loaded = dismissedSnap.hasData &&
        (hiddenSnap.hasData || hiddenSnap.hasError) &&
        (ordersSnap.hasData || ordersSnap.hasError);
    final anyOpen = loaded &&
        splitDoneRequests(groups, widget.days, ordersSnap.data, hiddenSnap.data ?? const {}).$1.isNotEmpty;
    final Widget child;
    if (todo.isNotEmpty) {
      child = Dismissible(
        key: ValueKey('dias-que-piden-${todo.map((g) => g.date).join()}'),
        onDismissed: (_) => _dismiss(todo, dismissed),
        child: _card(context, todo, dismissed, now),
      );
    } else if (anyOpen) {
      child = Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => _openPage(context),
          icon: const Text('🙋', style: TextStyle(fontSize: 16)),
          label: const Text('Ver días que piden'),
        ),
      );
    } else {
      child = const SizedBox(width: double.infinity);
    }
    return AnimatedSize(
      duration: Motion.of(context, Motion.medio),
      curve: Motion.curva,
      alignment: Alignment.topCenter,
      child: child,
    );
  }

  void _dismiss(List<RequestedDay> todo, Map<String, DateTime> current) => dismissRequestedDays(
        context,
        todo,
        current,
        onChange: (c) {
          if (mounted) setState(() => _changes.addAll(c));
        },
      );

  Widget _card(BuildContext context, List<RequestedDay> todo, Map<String, DateTime> dismissed, DateTime now) {
    final theme = Theme.of(context);
    final toOpen = [
      for (final g in todo)
        if (requestStatus(g, widget.days, now) == RequestStatus.porAbrir) g,
    ]..sort((a, b) => b.customers.compareTo(a.customers));
    final toTell = [
      for (final g in todo)
        if (requestStatus(g, widget.days, now) == RequestStatus.faltaAvisar) g,
    ];
    final unseen = todo.fold(0, (a, g) => a + g.requests.where((r) => !r.seen).length);
    final String title;
    final List<String> lines;
    if (toOpen.isNotEmpty) {
      final people = {
        for (final g in toOpen)
          for (final r in g.requests) r.customerId
      }.length;
      final top = toOpen.first;
      title = '$people ${people == 1 ? 'cliente pide' : 'clientes piden'} días';
      lines = [
        'El más pedido: ${dayLabel(top.date)} '
            '(${top.customers} ${top.customers == 1 ? 'cliente' : 'clientes'})',
        if (toTell.isNotEmpty) 'Falta avisar que abriste el ${dayLabel(toTell.first.date)}',
      ];
    } else {
      final people = {
        for (final g in toTell)
          for (final r in g.pending) r.customerId
      }.length;
      title = 'Falta avisarle a $people ${people == 1 ? 'cliente' : 'clientes'}';
      lines = ['Ya abriste el ${dayLabel(toTell.first.date)} y no saben'];
    }
    return PanCard(
      margin: const EdgeInsets.only(top: 6, bottom: 6),
      padding: const EdgeInsets.fromLTRB(16, 16, 4, 16),
      color: Pan.mielClara,
      onTap: () => _openPage(context),
      child: Row(
        children: [
          Badge(
            isLabelVisible: unseen > 0,
            label: Text('$unseen'),
            child: Container(
              width: 48,
              height: 48,
              decoration: const BoxDecoration(color: Pan.papel, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: const Text('🙋', style: TextStyle(fontSize: 24, height: 1)),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                for (final l in lines) Text(l, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Quitar',
            color: Pan.caramelo,
            icon: const Icon(Icons.close_rounded),
            onPressed: () => _dismiss(todo, dismissed),
          ),
        ],
      ),
    );
  }
}
