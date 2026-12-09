import '../models.dart';
import 'schedule.dart';

/// Franja de hora aproximada que puede sugerir un cliente.
class RequestBand {
  final String key;
  final String name;
  final int start;
  final int end;
  const RequestBand(this.key, this.name, this.start, this.end);

  /// "6:00 a 9:00".
  String get hours => '${clockLabel(start)} a ${clockLabel(end)}';
}

/// Las franjas, en orden del día. Las mismas llaves están en firestore.rules.
const requestBands = [
  RequestBand('temprano', 'Temprano', 6 * 60, 9 * 60),
  RequestBand('manana', 'En la mañana', 9 * 60, 12 * 60),
  RequestBand('mediodia', 'Al mediodía', 12 * 60, 15 * 60),
  RequestBand('tarde', 'En la tarde', 15 * 60, 18 * 60),
  RequestBand('noche', 'En la noche', 18 * 60, 21 * 60),
];

RequestBand? bandFor(String key) => requestBands.where((b) => b.key == key).firstOrNull;

/// Cuántos días hacia adelante se puede sugerir (de mañana en adelante).
const requestDaysAhead = 21;

/// Largo máximo de la nota del cliente (igual en firestore.rules).
const requestNoteMaxChars = 200;

/// Fechas que el cliente puede sugerir: de mañana a [requestDaysAhead] días.
List<String> suggestableDates(DateTime now) => [
      for (var i = 1; i <= requestDaysAhead; i++) dateKey(DateTime(now.year, now.month, now.day + i)),
    ];

/// Las sugerencias de un mismo día, juntas, para que el dueño decida si lo abre.
class RequestedDay {
  final String date;
  final List<DayRequest> requests;
  const RequestedDay(this.date, this.requests);

  int get customers => requests.length;

  /// Cuántos clientes quieren cada franja, en orden del día (solo las que alguien pidió).
  List<(RequestBand, int)> get bands => [
        for (final b in requestBands)
          if (requests.where((r) => r.band == b.key).length case final n when n > 0) (b, n),
      ];

  /// Dónde lo quieren: '' = a domicilio. Del más pedido al menos.
  List<(String, int)> get places {
    final m = <String, int>{};
    for (final r in requests) {
      m[r.place] = (m[r.place] ?? 0) + 1;
    }
    return m.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// Piezas que le gustaría a la gente, por pan. Del más pedido al menos.
  List<(String, int)> get pieces {
    final m = <String, int>{};
    for (final r in requests) {
      for (final e in r.items.entries) {
        m[e.key] = (m[e.key] ?? 0) + e.value;
      }
    }
    return m.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
  }

  int get totalPieces => requests.fold(0, (a, r) => a + r.pieces);

  /// Los que todavía esperan respuesta (que abras el día o que les digas que no).
  List<DayRequest> get pending => requests.where((r) => !r.notified && !r.answered).toList();

  /// De los que esperan, los que ya dejaron todo listo: su pedido se hace solo al decir que sí.
  List<DayRequest> get autoOrders => pending.where((r) => r.order != null).toList();

  /// Horario sugerido para abrir: del inicio de la franja más temprana pedida
  /// al final de la más tarde.
  (int, int) get suggestedHours {
    final b = bands.map((x) => x.$1).toList();
    if (b.isEmpty) return (8 * 60, 11 * 60);
    return (b.first.start, b.last.end);
  }

  bool get hasNew => requests.any((r) => !r.seen);
}

/// Agrupa por día las sugerencias de hoy en adelante, del día más cercano al más lejano.
List<RequestedDay> groupRequests(Iterable<DayRequest> all, DateTime now) {
  final today = dateKey(now);
  final byDate = <String, List<DayRequest>>{};
  for (final r in all) {
    if (r.date.compareTo(today) < 0) continue;
    byDate.putIfAbsent(r.date, () => []).add(r);
  }
  final dates = byDate.keys.toList()..sort();
  return [
    for (final d in dates)
      RequestedDay(d, byDate[d]!..sort((a, b) => a.customerName.compareTo(b.customerName))),
  ];
}

/// En qué va un día que piden los clientes.
enum RequestStatus {
  /// Todavía no abres ese día.
  porAbrir,

  /// Ya lo abriste y se puede pedir, pero falta avisarle a alguien.
  faltaAvisar,

  /// Ya lo abriste y ya les avisaste (o ya empezaste a repartir): no hay nada que hacer.
  atendido,
}

/// Cualquier reparto de esa fecha cuenta como "ya lo abriste", aunque lo hayas
/// pausado o ya estés repartiendo. Solo se puede avisar mientras se puede pedir.
/// Un día sin abrir al que ya le dijiste que no a todos también está atendido.
RequestStatus requestStatus(RequestedDay g, List<DeliveryDay> days, DateTime now) {
  if (!days.any((d) => d.day == g.date)) {
    return g.pending.isEmpty ? RequestStatus.atendido : RequestStatus.porAbrir;
  }
  final orderable = orderableDays(days, now).any((d) => d.day == g.date);
  return orderable && g.pending.isNotEmpty ? RequestStatus.faltaAvisar : RequestStatus.atendido;
}

/// ¿Quitaste este día del aviso de "Días de entrega"? [dismissed] guarda, por
/// fecha, la sugerencia más nueva que había cuando lo quitaste: si alguien lo
/// pide (o cambia lo que pidió) después, vuelve a salir.
bool isDismissed(RequestedDay g, Map<String, DateTime> dismissed) {
  final until = dismissed[g.date];
  if (until == null) return false;
  return g.requests.every((r) => r.createdAt == null || !r.createdAt!.isAfter(until));
}

/// Hasta cuándo quitar el día: la hora (del servidor) de la sugerencia más nueva,
/// para que no importe si el reloj del celular va atrasado.
DateTime dismissUntil(RequestedDay g, DateTime now) {
  DateTime? last;
  for (final r in g.requests) {
    final c = r.createdAt;
    if (c != null && (last == null || c.isAfter(last))) last = c;
  }
  return last ?? now;
}

/// Los días que todavía te piden algo (para la tarjeta amarilla de "Días de
/// entrega"): sin abrir, o abiertos sin avisar. No salen los que ya atendiste,
/// los que quitaste, ni (si pasas [orders]) los que ya pidieron todos.
List<RequestedDay> needingAttention(
  List<RequestedDay> groups,
  List<DeliveryDay> days,
  Map<String, DateTime> dismissed,
  DateTime now, {
  Iterable<BakeryOrder>? orders,
}) =>
    [
      for (final g in groups)
        if (requestStatus(g, days, now) != RequestStatus.atendido &&
            !isDismissed(g, dismissed) &&
            !(orders != null && _everyoneOrdered(g, days, customersWhoOrdered(g.date, orders))))
          g,
    ];

// ---------- Ya atendidos: se van de "Días que piden" ----------
//
// Un día que ya abriste, avisaste y en el que todos ya pidieron no tiene nada
// más que hacer: se va solo a "Ya atendidos" (abajo, plegado). También los que
// ya empezaste a repartir y los que quitas a mano con la ✕ o deslizando. No se
// borra nada: si alguien más pide ese día, vuelve a salir.

/// Por qué un día ya no sale arriba en "Días que piden".
enum RequestDoneReason {
  /// Ya lo abriste y todos los que lo pidieron ya hicieron su pedido.
  todosPidieron,

  /// Ya empezaste a repartir todos los repartos de esa fecha: ya nadie puede pedir.
  yaRepartiste,

  /// Les dijiste que ese día no habrá pan.
  lesDijisteQueNo,

  /// Lo quitaste a mano (✕ o deslizando).
  loQuitaste,
}

/// ¿Abriste ese día y todos los que lo pidieron ya hicieron su pedido?
/// [ordered] = [customersWhoOrdered] de esa fecha (null = todavía no se sabe).
bool _everyoneOrdered(RequestedDay g, List<DeliveryDay> days, Set<String>? ordered) =>
    ordered != null &&
    days.any((d) => d.day == g.date) &&
    g.requests.every((r) => ordered.contains(r.customerId));

/// Por qué [g] ya no sale arriba en "Días que piden" (null = sí sale).
/// [hidden] son los que quitaste a mano (fecha → hasta cuándo, como [isDismissed]).
RequestDoneReason? requestDoneReason(
  RequestedDay g,
  List<DeliveryDay> days,
  Set<String>? ordered,
  Map<String, DateTime> hidden,
) {
  if (_everyoneOrdered(g, days, ordered)) return RequestDoneReason.todosPidieron;
  final same = days.where((d) => d.day == g.date);
  if (same.isNotEmpty && same.every((d) => d.closed)) return RequestDoneReason.yaRepartiste;
  if (g.requests.isNotEmpty && g.requests.every((r) => r.state == DayRequestState.rechazada)) {
    return RequestDoneReason.lesDijisteQueNo;
  }
  if (isDismissed(g, hidden)) return RequestDoneReason.loQuitaste;
  return null;
}

/// Lo que dice "Ya atendidos" de cada día.
String doneReasonText(RequestDoneReason why, int customers) => switch (why) {
      RequestDoneReason.todosPidieron =>
        customers == 1 ? '🛍️ Ya hizo su pedido' : '🛍️ Todos ya hicieron su pedido',
      RequestDoneReason.yaRepartiste => '🚚 Ya empezaste a repartir',
      RequestDoneReason.lesDijisteQueNo => '❌ Les avisaste que no habrá pan',
      RequestDoneReason.loQuitaste => 'Lo quitaste de la lista',
    };

/// Los días que siguen arriba en "Días que piden" (los que todavía tienen algo
/// que hacer) y los que ya se fueron a "Ya atendidos", con su razón.
(List<RequestedDay>, List<(RequestedDay, RequestDoneReason)>) splitDoneRequests(
  List<RequestedDay> groups,
  List<DeliveryDay> days,
  Iterable<BakeryOrder>? orders,
  Map<String, DateTime> hidden,
) {
  final open = <RequestedDay>[];
  final done = <(RequestedDay, RequestDoneReason)>[];
  for (final g in groups) {
    final why =
        requestDoneReason(g, days, orders == null ? null : customersWhoOrdered(g.date, orders), hidden);
    if (why == null) {
      open.add(g);
    } else {
      done.add((g, why));
    }
  }
  return (open, done);
}

/// Lo que se guarda al quitar [toDismiss] del aviso, y de paso se borran las
/// fechas que ya pasaron para que no crezca (null = borrar).
Map<String, DateTime?> dismissChanges(
  Iterable<RequestedDay> toDismiss,
  Map<String, DateTime> current,
  DateTime now,
) {
  final today = dateKey(now);
  return {
    for (final d in current.keys)
      if (d.compareTo(today) < 0) d: null,
    for (final g in toDismiss) g.date: dismissUntil(g, now),
  };
}

/// Sugerencias nuevas (que el dueño no ha visto) de hoy en adelante.
int unseenRequests(Iterable<DayRequest> all, DateTime now) {
  final today = dateKey(now);
  return all.where((r) => !r.seen && r.date.compareTo(today) >= 0).length;
}

/// Clientes que pidieron alguno de [dates] y siguen esperando respuesta.
List<DayRequest> toNotify(Iterable<DayRequest> all, Iterable<String> dates) {
  final set = dates.toSet();
  return all.where((r) => set.contains(r.date) && !r.notified && !r.answered).toList();
}

/// El mensaje que les llega a quienes solo sugirieron el día (versión vieja de la
/// app, sin pan elegido). [dayText] es "viernes 28 de noviembre".
String openedDayMessage(String dayText) =>
    '¡Abrimos el $dayText como lo pediste! 🥐 Ya puedes hacer tu pedido en la app.';

/// El aviso que les llega cuando les dices que no (igual que en functions/index.js).
(String, String) noBreadMessage(String dayText) => (
      '😔 El $dayText no habrá pan',
      'No vamos a poder abrir ese día, así que tu pedido NO se hizo y no tienes que pagar nada. '
          'Si quieres, pide para otro día en la app 🐻',
    );

/// El aviso que les llega cuando su pedido se hace solo (el resto lo arma el servidor).
String autoOrderTitle(String dayText) => '✅ ¡Abrimos el $dayText! Tu pedido ya quedó';

/// Lo que contestó el servidor al decir que sí o que no a un día.
class DayAnswer {
  /// A quiénes se les hizo su pedido.
  final List<String> done;

  /// A quiénes no se les pudo hacer, y por qué (ya les llegó aviso para que pidan ellos).
  final List<(String, String)> failed;

  /// Los que solo sugirieron (app vieja): les llegó "ya puedes pedir".
  final List<String> told;

  /// Los que ya tenían pedido para ese día: no se les hizo otro.
  final List<String> already;

  /// A quiénes les dijiste que no.
  final List<String> rejected;

  /// A cuántos no les llegó el aviso (no tienen avisos prendidos).
  final int noPush;

  const DayAnswer({
    this.done = const [],
    this.failed = const [],
    this.told = const [],
    this.already = const [],
    this.rejected = const [],
    this.noPush = 0,
  });

  factory DayAnswer.fromMap(Map<Object?, Object?> m) {
    List<String> names(Object? v) => [for (final x in (v as List? ?? const [])) '$x'];
    return DayAnswer(
      done: names(m['hechos']),
      failed: [
        for (final f in (m['fallos'] as List? ?? const []))
          if (f is Map) ('${f['nombre'] ?? 'Cliente'}', '${f['motivo'] ?? ''}'),
      ],
      told: names(m['avisados']),
      already: names(m['yaTenian']),
      rejected: names(m['rechazadas']),
      noPush: (m['sinAvisos'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isEmpty => done.isEmpty && failed.isEmpty && told.isEmpty && already.isEmpty && rejected.isEmpty;
}

/// Limpia la nota. Vacía si no escribió nada.
String cleanRequestNote(String text) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t.length > requestNoteMaxChars ? t.substring(0, requestNoteMaxChars) : t;
}

/// Lo que dice una sugerencia en corto: "En la mañana (9:00 a 12:00) · FIME · 4 piezas".
String requestSummary(DayRequest r) {
  final b = bandFor(r.band);
  return [
    if (b != null) '${b.name} (${b.hours})',
    r.place.isEmpty ? 'a domicilio' : 'en ${r.place}',
    if (r.pieces > 0) '${r.pieces} ${r.pieces == 1 ? 'pieza' : 'piezas'}',
  ].join(' · ');
}

// ---------- Del día pedido al pedido ----------
//
// El cliente pide un día que no está abierto y deja todo listo (pan, dirección,
// pago). Cuando el dueño dice que sí (abre ese día), su pedido se hace solo en el
// servidor y le llega aviso; si dice que no, le llega un aviso claro de que ese
// día no habrá pan. Solo si su pedido no se pudo hacer solo (o si viene de una
// versión vieja de la app, que solo sugería), le sale arriba "¡Abrimos el día que
// pediste!" con un botón que le llena el carrito y le deja puesto el día y la hora.

/// Los días que pidió cuyo día ya se puede pedir y que él tiene que pedir: los de
/// la versión vieja (sin pan elegido) o los que no se pudieron hacer solos. Sin
/// los que ya tienen pedido en esa fecha (sin contar los cancelados).
List<DayRequest> readyToOrder(
  Iterable<DayRequest> mine,
  List<DeliveryDay> days,
  Iterable<BakeryOrder> myOrders,
  DateTime now,
) {
  final open = {for (final d in orderableDays(days, now)) d.day};
  final ordered = orderedDates(myOrders);
  return [
    for (final r in mine)
      if (open.contains(r.date) &&
          !ordered.contains(r.date) &&
          (r.state == DayRequestState.fallo || (r.order == null && !r.answered)))
        r
  ]..sort((a, b) => a.date.compareTo(b.date));
}

/// Los días que pidió y a los que le dijeron que no (de hoy en adelante), para
/// que le salga claro arriba hasta que lo quite.
List<DayRequest> rejectedDays(Iterable<DayRequest> mine, DateTime now) {
  final today = dateKey(now);
  return [
    for (final r in mine)
      if (r.state == DayRequestState.rechazada && r.date.compareTo(today) >= 0) r
  ]..sort((a, b) => a.date.compareTo(b.date));
}

/// Para "Mis pedidos": los días que pidió con todo listo (de hoy en adelante)
/// que todavía no son pedido: esperando, no habrá pan o no se pudo.
List<DayRequest> dayOrdersToShow(Iterable<DayRequest> mine, DateTime now) {
  final today = dateKey(now);
  return [
    for (final r in mine)
      if (r.order != null && r.state != DayRequestState.pedido && r.date.compareTo(today) >= 0) r
  ]..sort((a, b) => a.date.compareTo(b.date));
}

/// En qué va, en corto, para el cliente.
String requestStateText(DayRequest r, {bool dayOpen = false}) => switch (r.state) {
      DayRequestState.pedido => 'Ya es pedido: míralo en Mis pedidos',
      DayRequestState.rechazada => 'Ese día no habrá pan. Tu pedido no se hizo.',
      DayRequestState.fallo => 'Abrimos, pero tu pedido no se pudo hacer solo. Pídelo tú.',
      DayRequestState.esperando when r.order == null =>
        dayOpen || r.notified ? '¡Ese día ya está abierto! Ya puedes pedir.' : 'Esperando respuesta',
      DayRequestState.esperando => 'Esperando respuesta: si abrimos, tu pedido se hace solo',
    };

/// Fechas (AAAA-MM-DD) en las que hay un pedido que no se canceló.
Set<String> orderedDates(Iterable<BakeryOrder> orders) => {
      for (final o in orders)
        if (o.status != OrderStatus.cancelado) dayDateOf(o.deliveryDate)
    };

/// Quiénes ya hicieron su pedido para [date] (cualquier reparto de esa fecha,
/// sin contar los cancelados). Para que el dueño vea quién falta.
Set<String> customersWhoOrdered(String date, Iterable<BakeryOrder> orders) => {
      for (final o in orders)
        if (o.status != OrderStatus.cancelado && dayDateOf(o.deliveryDate) == date) o.customerId
    };

bool _samePlace(DayRequest r, DeliveryDay d) =>
    r.place.isEmpty ? d.pickup == null : d.pickup?.name.trim().toLowerCase() == r.place.trim().toLowerCase();

bool _inBand(String slot, RequestBand b) {
  final m = slotMinute(slot);
  return m >= b.start && m < b.end;
}

/// Qué reparto de esa fecha le toca: el del mismo lugar (a domicilio o el
/// punto) que tenga horario en su franja; si no, el del mismo lugar; si no, el
/// que caiga en su hora; si no, el primero. Null si esa fecha no se puede pedir.
DeliveryDay? dayForRequest(DayRequest r, List<DeliveryDay> days, DateTime now) {
  final same = orderableDays(days, now).where((d) => d.day == r.date).toList();
  if (same.isEmpty) return null;
  final b = bandFor(r.band);
  bool fits(DeliveryDay d) => b != null && d.slots.any((s) => _inBand(s, b));
  return same.where((d) => _samePlace(r, d) && fits(d)).firstOrNull ??
      same.where((d) => _samePlace(r, d)).firstOrNull ??
      same.where(fits).firstOrNull ??
      same.first;
}

/// El horario que se deja puesto: el primero que empieza dentro de su franja.
/// Null si ninguno cae ahí (entonces él lo elige).
String? slotForRequest(DayRequest r, DeliveryDay day) {
  final b = bandFor(r.band);
  if (b == null) return null;
  return day.slots.where((s) => _inBand(s, b)).firstOrNull;
}

/// El pan que pidió, ya con los productos del menú (por nombre). Se saltan los
/// que ya no están o están agotados.
List<(Product, int)> requestProducts(DayRequest r, Iterable<Product> products) {
  final byName = {
    for (final p in products)
      if (p.available) p.name.trim().toLowerCase(): p
  };
  return [
    for (final e in r.items.entries)
      if (e.value > 0 && byName[e.key.trim().toLowerCase()] != null) (byName[e.key.trim().toLowerCase()]!, e.value),
  ];
}

/// "10 Chocolatín · 2 Donas" de lo que pidió (vacío si no dijo qué pan).
String requestItemsText(DayRequest r) =>
    [for (final e in r.items.entries) if (e.value > 0) '${e.value} ${e.key}'].join(' · ');
