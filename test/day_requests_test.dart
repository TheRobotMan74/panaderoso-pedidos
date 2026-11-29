import 'package:flutter_test/flutter_test.dart';
import 'package:panaderoso_pedidos/logic/day_requests.dart';
import 'package:panaderoso_pedidos/models.dart';

DayRequest req(String uid, String date, String band,
        {String place = '',
        Map<String, int> items = const {},
        bool seen = false,
        bool notified = false,
        DateTime? createdAt}) =>
    DayRequest(
      id: DayRequest.idFor(uid, date),
      customerId: uid,
      customerName: uid,
      date: date,
      band: band,
      place: place,
      items: items,
      seen: seen,
      notified: notified,
      createdAt: createdAt,
    );

void main() {
  final now = DateTime(2026, 11, 24, 10);

  test('fechas para sugerir: de mañana a 21 días', () {
    final d = suggestableDates(now);
    expect(d.first, '2026-11-25');
    expect(d.length, requestDaysAhead);
    expect(d.last, '2026-12-15');
  });

  test('agrupa por día, quita los pasados y cuenta horas, lugares y pan', () {
    final groups = groupRequests([
      req('ana', '2026-11-28', 'manana', items: {'Chocolatín': 3}),
      req('beto', '2026-11-28', 'temprano', items: {'Chocolatín': 2, 'Donas': 4}),
      req('caro', '2026-11-28', 'manana', place: 'FIME'),
      req('dan', '2026-11-26', 'tarde'),
      req('eli', '2026-11-20', 'tarde'), // ya pasó
    ], now);
    expect(groups.map((g) => g.date), ['2026-11-26', '2026-11-28']);
    final g = groups[1];
    expect(g.customers, 3);
    expect(g.bands.map((b) => (b.$1.key, b.$2)), [('temprano', 1), ('manana', 2)]);
    expect(g.places, [('', 2), ('FIME', 1)]);
    expect(g.pieces, [('Chocolatín', 5), ('Donas', 4)]);
    expect(g.totalPieces, 9);
    expect(g.suggestedHours, (6 * 60, 12 * 60));
  });

  test('a quién avisar y cuántas nuevas', () {
    final all = [
      req('ana', '2026-11-28', 'manana', seen: true),
      req('beto', '2026-11-28', 'tarde', notified: true, seen: true),
      req('caro', '2026-11-29', 'tarde'),
      req('dan', '2026-11-01', 'tarde'),
    ];
    expect(toNotify(all, ['2026-11-28']).map((r) => r.customerId), ['ana']);
    expect(unseenRequests(all, now), 1);
  });

  test('resumen y nota', () {
    expect(requestSummary(req('a', '2026-11-28', 'manana', items: {'Donas': 1})),
        'En la mañana (9:00 a 12:00) · a domicilio · 1 pieza');
    expect(requestSummary(req('a', '2026-11-28', 'noche', place: 'FIME')),
        'En la noche (18:00 a 21:00) · en FIME');
    expect(cleanRequestNote('  hola   mundo '), 'hola mundo');
    expect(cleanRequestNote('x' * 500).length, requestNoteMaxChars);
  });

  test('id y mapa', () {
    final r = DayRequest.fromMap('u_2026-11-28', {
      'customerId': 'u',
      'date': '2026-11-28',
      'band': 'tarde',
      'items': {'Donas': 2},
    });
    expect(r.pieces, 2);
    expect(DayRequest.idFor('u', '2026-11-28'), r.id);
    expect(r.toMap()['seen'], false);
  });

  group('la tarjeta amarilla de Días de entrega', () {
    DeliveryDay day(String date, {bool open = true, bool closed = false}) =>
        DeliveryDay(date: date, open: open, slots: const ['15:00'], closed: closed);
    final at = DateTime(2026, 11, 24, 9);

    test('se quita sola cuando ya abriste el día y ya les avisaste', () {
      final groups = groupRequests([
        req('ana', '2026-11-30', 'tarde', notified: true, seen: true),
      ], now);
      expect(requestStatus(groups.single, [day('2026-11-30')], now), RequestStatus.atendido);
      expect(needingAttention(groups, [day('2026-11-30')], const {}, now), isEmpty);
    });

    test('sigue mientras no abres el día o falta avisar', () {
      final groups = groupRequests([
        req('ana', '2026-11-30', 'tarde'),
        req('beto', '2026-12-02', 'manana'),
      ], now);
      final days = [day('2026-11-30')];
      expect(requestStatus(groups[0], days, now), RequestStatus.faltaAvisar);
      expect(requestStatus(groups[1], days, now), RequestStatus.porAbrir);
      expect(needingAttention(groups, days, const {}, now).map((g) => g.date), ['2026-11-30', '2026-12-02']);
    });

    test('un segundo reparto (fecha-2), pausado o ya repartiendo cuenta como abierto', () {
      final g = groupRequests([req('ana', '2026-11-30', 'tarde')], now).single;
      expect(requestStatus(g, [day('2026-11-30-2')], now), RequestStatus.faltaAvisar);
      // Ya no se puede pedir: no tiene caso avisarles, ya no estorba.
      expect(requestStatus(g, [day('2026-11-30', open: false)], now), RequestStatus.atendido);
      expect(requestStatus(g, [day('2026-11-30', closed: true)], now), RequestStatus.atendido);
    });

    test('quitarla a mano: se va hasta que alguien más pide ese día', () {
      final first = groupRequests([req('ana', '2026-12-02', 'tarde', createdAt: at)], now);
      final changes = dismissChanges(first, {'2026-11-20': at}, now);
      // De paso se borra la fecha que ya pasó.
      expect(changes, {'2026-11-20': null, '2026-12-02': at});
      final dismissed = {'2026-12-02': at};
      expect(isDismissed(first.single, dismissed), isTrue);
      expect(needingAttention(first, const [], dismissed, now), isEmpty);

      final later = groupRequests([
        req('ana', '2026-12-02', 'tarde', createdAt: at),
        req('beto', '2026-12-02', 'manana', createdAt: at.add(const Duration(hours: 3))),
      ], now);
      expect(isDismissed(later.single, dismissed), isFalse);
      expect(needingAttention(later, const [], dismissed, now).single.customers, 2);
    });

    test('hasta cuándo: la sugerencia más nueva, o ahorita si no trae hora', () {
      final g = groupRequests([
        req('ana', '2026-12-02', 'tarde', createdAt: at),
        req('beto', '2026-12-02', 'tarde', createdAt: at.add(const Duration(minutes: 5))),
        req('caro', '2026-12-02', 'tarde'),
      ], now)
          .single;
      expect(dismissUntil(g, now), at.add(const Duration(minutes: 5)));
      final sinHora = groupRequests([req('ana', '2026-12-02', 'tarde')], now).single;
      expect(dismissUntil(sinHora, now), now);
      expect(isDismissed(sinHora, {'2026-12-02': now}), isTrue);
    });
  });
}
