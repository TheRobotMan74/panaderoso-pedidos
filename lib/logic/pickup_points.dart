import '../models.dart';

/// Lugares de entrega especial (Acuity, FIME…): los que el cliente puede elegir
/// cualquier día y cómo se etiquetan los días en las pantallas del dueño.

/// Los lugares guardados que el cliente puede elegir en "Entregar en" en un día
/// a domicilio (el dueño los prende en Ajustes → Entrega especial).
List<PickupPoint> customerPickupPoints(Iterable<PickupPoint> saved) => [
      for (final p in saved)
        if (p.forCustomers) p,
    ];

/// El lugar que eligió el cliente, si todavía se puede elegir (el dueño lo pudo
/// apagar mientras pedía). Null = a domicilio.
PickupPoint? chosenPickupPoint(Iterable<PickupPoint> saved, String? name) {
  if (name == null || name.trim().isEmpty) return null;
  final key = name.trim().toLowerCase();
  for (final p in customerPickupPoints(saved)) {
    if (p.name.toLowerCase() == key) return p;
  }
  return null;
}

/// Pone [p] en la lista de lugares guardados: si ya estaba (por nombre, o el que
/// se está cambiando en [replacing]) se queda en su lugar; si no, va al final.
/// Con [keepCustomerSwitch] (al abrir un día especial) no se le apaga el switch
/// "lo pueden elegir los clientes" que ya tenía.
List<PickupPoint> upsertPickupPoint(
  List<PickupPoint> list,
  PickupPoint p, {
  PickupPoint? replacing,
  bool keepCustomerSwitch = false,
}) {
  final target = replacing ?? p;
  final i = list.indexWhere((q) => q.sameAs(target));
  final keep = keepCustomerSwitch && i >= 0 && list[i].forCustomers;
  final next = keep ? p.copyWith(forCustomers: true) : p;
  final out = <PickupPoint>[];
  for (final (j, q) in list.indexed) {
    if (j == i) {
      out.add(next);
    } else if (!q.sameAs(next) && !q.sameAs(target)) {
      out.add(q);
    }
  }
  if (i < 0) out.add(next);
  return out;
}

/// El lugar de un grupo de pedidos (un día o un reparto): solo si TODOS son para
/// recoger en el mismo lugar, como en un día especial. Un día a domicilio en el
/// que algunos eligieron "Entrega en Acuity" sigue siendo a domicilio (null).
String? sharedPickupName(Iterable<BakeryOrder> orders) {
  String? name;
  for (final o in orders) {
    if (!o.isPickup) return null;
    if (name != null && name.toLowerCase() != o.pickupName!.toLowerCase()) return null;
    name ??= o.pickupName;
  }
  return name;
}

/// Fecha (id del reparto) → lugar, para los días en que todos recogen en el mismo
/// lugar (días especiales). Los chips del dueño dicen "📍 FIME · vie 28".
Map<String, String> pickupNameByDate(Iterable<BakeryOrder> orders) {
  final byDate = <String, List<BakeryOrder>>{};
  for (final o in orders) {
    (byDate[o.deliveryDate] ??= []).add(o);
  }
  return {
    for (final e in byDate.entries) e.key: ?sharedPickupName(e.value),
  };
}
