import '../models.dart';
import 'schedule.dart';

/// Cambiar la fecha (y el horario) de UN pedido. Lo hace el dueño desde la
/// tarjeta del pedido en Pedidos o desde el Historial, por ejemplo cuando un
/// cliente despistado pidió para el sábado un pan que ya le llevaste el martes.
///
/// Se puede aunque ya esté entregado, a un día que ya pasó, a un día cerrado o
/// sin reparto, y aunque se pase del cupo (solo se avisa). El dueño lo escribe
/// directo en el pedido (las reglas ya se lo dejan) y el servidor recuenta solo el
/// cupo de los dos días (recontarCupoPorPedido). Historial, Ventas, Demanda y la
/// ruta salen de deliveryDate, así que se acomodan solos.
///
/// No toca la tarjeta de lealtad (cuenta por fecha de compra), el saldo a favor
/// ni el pan de bienvenida: el pedido es el mismo, solo cambia de día.

/// Se le avisa al cliente solo si su pedido todavía no se entrega y tiene la
/// app (los anotados a mano no tienen cuenta). Si ya se entregó, el cambio es
/// solo para que tus cuentas queden bien: no hace falta molestarlo.
bool moveCanNotify(BakeryOrder o) => o.isPending && o.customerId.isNotEmpty && !o.manual;

/// El horario que se propone al pasarlo a [day]: el mismo si ese reparto lo
/// tiene; si no, el más cercano. Sin reparto (o sin horarios), el mismo de antes.
String moveDefaultSlot(BakeryOrder o, DeliveryDay? day) {
  final slots = [...?day?.slots];
  final current = o.slot.isEmpty ? '12:00' : o.slot;
  if (slots.isEmpty || slots.contains(current)) return current;
  final m = slotMinute(current);
  return slots.reduce((a, b) => (slotMinute(a) - m).abs() <= (slotMinute(b) - m).abs() ? a : b);
}

/// ¿Quedaría igual que como está? (entonces no hay nada que guardar).
bool moveIsSame(BakeryOrder o, {required String to, required String slot, required int slotMinutes}) =>
    o.deliveryDate == to && o.slot == slot && o.slotMinutes == slotMinutes;

/// Lo que cambia en el pedido. "movedFrom" es lo que ve el cliente en su pedido
/// pendiente ("Cambiamos tu entrega") y tú en la tarjeta ("Movido del…"). Si lo
/// regresas justo a como estaba antes de moverlo, el letrero se quita.
Map<String, dynamic> moveOrderChanges(
  BakeryOrder o, {
  required String to,
  required String slot,
  required int slotMinutes,
}) {
  final back = o.wasMoved && o.movedFromDate == to && o.movedFromSlot == slot;
  return {
    'deliveryDate': to,
    'slot': slot,
    'slotMinutes': slotMinutes,
    'movedFrom': back ? null : {'date': o.deliveryDate, 'slot': o.slot, 'slotMinutes': o.slotMinutes},
    // Si todavía no se entrega, el aviso de "ya voy cerca" vuelve a servir el día nuevo.
    if (o.isPending) ...{'nearNotified': false, 'llegadaAvisada': false},
  };
}

/// Si el pedido y el día nuevo no se entregan igual (a domicilio o en un punto
/// como FIME), qué decirle al dueño. El pedido se queda con su lugar de entrega:
/// él decide. Null si coinciden o si ya se entregó (ahí solo se corrige la fecha).
String? movePlaceNote(BakeryOrder o, DeliveryDay? day) {
  if (!o.isPending) return null;
  final point = day?.pickup?.name;
  final mine = o.isPickup ? o.pickupName : null;
  if (point == mine) return null;
  if (mine == null) {
    return 'Ese día se entrega en $point, pero este pedido es a domicilio: se queda con su dirección.';
  }
  if (point == null) {
    return day == null
        ? 'Este pedido es para recoger en $mine: se queda así.'
        : 'Ese día es a domicilio, pero este pedido es para recoger en $mine: se queda así.';
  }
  return 'Ese día se entrega en $point, pero este pedido es para recoger en $mine: se queda así.';
}
