import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../logic/day_route.dart';
import '../../logic/geo.dart';
import '../../logic/schedule.dart';
import '../../models.dart';
import '../fold_memory.dart';
import '../format.dart';
import '../theme.dart';
import '../widgets.dart';
import 'day_route_map.dart';

/// Llave del plegado del mapa en Pedidos (se recuerda en el celular).
const routeMapFoldKey = 'pedidos|mapa';

/// "Hoy", "Mañana" o "Jueves 3", y si ese día hay más de un reparto,
/// "Jueves 3 · 7:45 · Acuity".
String routeDayName(String dayId, Iterable<DeliveryDay> days, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final date = dayDateOf(dayId);
  final String name;
  if (date == dateKey(n)) {
    name = 'Hoy';
  } else if (date == dateKey(DateTime(n.year, n.month, n.day + 1))) {
    name = 'Mañana';
  } else {
    name = capitalize(DateFormat('EEEE d', 'es_MX').format(parseDateKey(date)));
  }
  final tag = repartoTag(dayId, days);
  return tag == null ? name : '$name · $tag';
}

/// Arriba de Pedidos: el mapa de la ruta en una tarjeta que se pliega para que
/// no estorbe (empieza plegada y se recuerda como la dejaste), con los días que
/// tienen pedidos en fila para cambiar de uno a otro, incluidos los repartos
/// extra del mismo día.
class RouteMapCard extends StatelessWidget {
  /// Pedidos de cada reparto ya en orden de ruta, del más próximo al más lejano.
  final Map<String, List<BakeryOrder>> routes;

  /// El reparto que se ve en el mapa (una llave de [routes]).
  final String selected;
  final ValueChanged<String> onSelect;
  final Map<String, DeliveryDay> days;
  final AppConfig cfg;

  /// Abre la pantalla para cambiar el orden de ese reparto.
  final void Function(String dayId, List<BakeryOrder> route, bool manual) onEdit;

  /// Para pruebas: el mapa de Google no se dibuja en las pruebas de widgets.
  final bool showMap;

  const RouteMapCard({
    super.key,
    required this.routes,
    required this.selected,
    required this.onSelect,
    required this.days,
    required this.cfg,
    required this.onEdit,
    this.showMap = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final open = FoldMemory.isOpen(routeMapFoldKey, byDefault: false);
    final dayId = routes.containsKey(selected) ? selected : routes.keys.first;
    final stops = routes[dayId]!;
    final manual = days[dayId]?.routeOrder.isNotEmpty ?? false;
    final n = stops.length;
    final located = stops.where((o) => o.hasLocation).length;
    final km = dayRouteMeters(stops, cfg);
    final summary = [
      routeDayName(dayId, days.values),
      // Espacios que no se parten: "≈ 26.4 km" no queda en dos renglones.
      '$n\u00A0${n == 1 ? 'parada' : 'paradas'}',
      if (located > 0) '≈\u00A0${distanceLabel(km).replaceAll(' ', '\u00A0')}',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: PanCard(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Su propio nodo para lectores de pantalla (si no, el botón de
            // plegar se traga los días y el mapa de abajo).
            Semantics(
              container: true,
              child: FoldHeader(
                open: open,
                onTap: () => FoldMemory.set(routeMapFoldKey, !open),
                semanticsLabel: open ? 'Plegar el mapa' : 'Abrir el mapa',
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: const BoxDecoration(color: Pan.harina, shape: BoxShape.circle),
                      child: const Icon(Icons.map_rounded, color: Pan.caramelo, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Mapa de la ruta', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 2),
                          AnimatedSwitcher(
                            duration: Motion.of(context, Motion.rapido),
                            child: Text(
                              summary,
                              key: ValueKey(summary),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            FoldBody(
              open: open,
              child: Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (routes.length > 1) ...[
                      _DayStrip(
                        routes: routes,
                        selected: dayId,
                        days: days,
                        onSelect: onSelect,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (showMap)
                      DayRouteMap(
                        date: dayId,
                        stops: stops,
                        base: basePoint(cfg),
                        returnToBase: cfg.routeReturn,
                        manual: manual,
                        embedded: true,
                        onEdit: () => onEdit(dayId, stops, manual),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Fila de días (como en el calendario): toca uno para verlo en el mapa.
class _DayStrip extends StatelessWidget {
  final Map<String, List<BakeryOrder>> routes;
  final String selected;
  final Map<String, DeliveryDay> days;
  final ValueChanged<String> onSelect;
  const _DayStrip({required this.routes, required this.selected, required this.days, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final ids = routes.keys.toList();
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: ids.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final id = ids[i];
          final date = parseDateKey(id);
          final on = id == selected;
          final day = days[id];
          // Si hay dos repartos ese día, o es un día de punto fijo, se dice cuál.
          final extra = day?.pickup?.name ??
              (repartoTag(id, days.values) == null || day == null ? null : clockLabel(dayStartMinute(day)));
          final n = routes[id]!.length;
          return Semantics(
            button: true,
            selected: on,
            label: '${routeDayName(id, days.values)}, $n ${n == 1 ? 'parada' : 'paradas'}',
            onTap: () => onSelect(id),
            excludeSemantics: true,
            child: Pressable(
              onTap: () => onSelect(id),
              child: AnimatedContainer(
                duration: Motion.of(context, Motion.medio),
                curve: Motion.curva,
                width: 64,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  gradient: on ? Pan.gradienteMiel : null,
                  color: on ? null : Pan.crema,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: on ? Colors.transparent : const Color(0xFFEADCC4)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(DateFormat('EEE', 'es_MX').format(date).replaceAll('.', '').toUpperCase(),
                        style:
                            const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Pan.tostado)),
                    Text('${date.day}',
                        style: const TextStyle(
                            fontFamily: 'Fraunces',
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: Pan.cacao,
                            height: 1.15)),
                    if (extra != null)
                      Text(extra,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Pan.canela)),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.place_rounded, size: 12, color: on ? Pan.tostado : Pan.caramelo),
                        const SizedBox(width: 1),
                        Text('$n',
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w800, color: Pan.tostado)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
