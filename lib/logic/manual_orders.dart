import '../models.dart';
import 'schedule.dart';
import 'stock.dart';

/// Pedidos a mano: los que anota el dueño para gente que le pidió por WhatsApp
/// o en persona y todavía no tiene la app (por ejemplo, la señora a la que le
/// llevaste 18 panes).
///
/// Se guardan en "orders" como cualquier pedido, así que cuentan igual en el
/// Historial (vendido y cobrado), la Demanda, el cupo del día y la ruta. Lo
/// distinto: no tienen cuenta (customerId vacío) y llevan manual = true, así que
/// no les llegan avisos, no suman a la tarjeta de lealtad, no llevan pan de
/// bienvenida y no salen en Clientes. Los escribe el dueño directo (las reglas
/// solo se lo dejan a él), sin pasar por hacerPedido: puede anotar un día que
/// ya pasó, hoy aunque ya hayas salido a repartir, o un día sin reparto abierto.

/// Letras máximas del nombre (igual que en las reglas).
const manualNameMax = 80;

/// Piezas como máximo por pan (para que un dedazo no anote 10,000).
const manualMaxQty = 999;

/// Panes del pedido, ya limpios: sin los que van en 0, y en los que tienen
/// sabores, [OrderItem.qty] es la suma de sus sabores (sin sabores en 0).
List<OrderItem> cleanManualItems(Iterable<OrderItem> items) {
  final out = <OrderItem>[];
  for (final i in items) {
    final f = i.flavors;
    if (f != null && f.isNotEmpty) {
      final flavors = {
        for (final e in f.entries)
          if (e.value > 0) e.key: e.value.clamp(0, manualMaxQty),
      };
      final qty = flavors.values.fold(0, (s, n) => s + n);
      if (qty > 0) {
        out.add(OrderItem(productId: i.productId, name: i.name, price: i.price, qty: qty, flavors: flavors));
      }
    } else if (i.qty > 0) {
      out.add(OrderItem(productId: i.productId, name: i.name, price: i.price, qty: i.qty.clamp(0, manualMaxQty)));
    }
  }
  return out;
}

/// Estado con el que se guarda: entregado, o si todavía no, el que ya traía
/// (si se está cambiando uno pendiente) o "confirmado" (tú mismo lo anotaste).
OrderStatus manualStatus({required bool delivered, OrderStatus? previous}) {
  if (delivered) return OrderStatus.entregado;
  return switch (previous) {
    OrderStatus.recibido || OrderStatus.confirmado || OrderStatus.enCamino => previous!,
    _ => OrderStatus.confirmado,
  };
}

/// Lo que se guarda en Firestore para un pedido a mano (al crearlo y al cambiarlo).
/// La fecha de creación la pone el Repo.
Map<String, dynamic> manualOrderData({
  required String name,
  String phone = '',
  String address = '',
  String addressNotes = '',
  double? lat,
  double? lng,
  required List<OrderItem> items,
  required String deliveryDate,
  required String slot,
  int slotMinutes = 60,
  required PaymentMethod payment,
  required bool paid,
  required bool delivered,
  OrderStatus? previous,
  int shippingFee = 0,
  String notes = '',
  PickupPoint? pickup,
}) {
  final clean = cleanManualItems(items);
  final pieces = clean.fold(0, (s, i) => s + i.qty);
  final subtotal = clean.fold(0.0, (s, i) => s + i.total);
  final fee = shippingFee < 0 ? 0 : shippingFee;
  final cash = payment == PaymentMethod.efectivo;
  return {
    'manual': true,
    'customerId': '',
    'customerName': _cut(name, manualNameMax),
    'phone': _cut(phone, 30),
    // Día especial: se entrega en el punto (como los pedidos de la app ese día).
    'address': pickup != null ? pickup.label : _cut(address, 300),
    'addressNotes': _cut(addressNotes, 300),
    'lat': pickup?.lat ?? lat,
    'lng': pickup?.lng ?? lng,
    'puntoEntrega': pickup?.name,
    'items': [for (final i in clean) i.toMap()],
    'pieces': pieces,
    'subtotal': subtotal,
    'shippingFee': fee,
    'total': subtotal + fee,
    'deliveryDate': deliveryDate,
    'slot': slot,
    'slotMinutes': slotMinutes,
    'paymentMethod': payment.name,
    'paymentVerified': !cash && paid,
    'cashCollected': cash && paid,
    'status': manualStatus(delivered: delivered, previous: previous).name,
    'notes': _cut(notes, 300),
  };
}

String _cut(String s, int max) {
  final t = s.trim();
  return t.length > max ? t.substring(0, max) : t;
}

/// Horario que se propone al anotar un pedido en [date].
/// - Con reparto que tiene horarios: hoy, el último que ya empezó (el que va o
///   el que acaba de pasar; antes del primero, el primero). Otro día, el primero.
/// - Sin reparto: hoy, la hora en punto de ahora; otro día, las 12:00.
String manualDefaultSlot(DeliveryDay? day, {required String date, required DateTime now}) {
  final slots = [...?day?.slots]..sort((a, b) => slotMinute(a).compareTo(slotMinute(b)));
  final isToday = dayDateOf(date) == dateKey(now);
  final nowMin = now.hour * 60 + now.minute;
  if (slots.isNotEmpty) {
    if (!isToday) return slots.first;
    return slots.lastWhere((s) => slotMinute(s) <= nowMin, orElse: () => slots.first);
  }
  return isToday ? slotKey(now.hour * 60) : '12:00';
}

/// Alguien que ya pediste a mano antes: al escribir su nombre se llenan su
/// teléfono y su dirección.
class ManualCustomer {
  final String name;
  final String phone;
  final String address;
  final String addressNotes;
  final double? lat;
  final double? lng;

  const ManualCustomer({
    required this.name,
    this.phone = '',
    this.address = '',
    this.addressNotes = '',
    this.lat,
    this.lng,
  });
}

String _plainName(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Clientes de pedidos a mano, del más reciente al más viejo, sin repetir
/// nombre (sin importar mayúsculas). Los de días especiales no traen dirección.
List<ManualCustomer> manualCustomers(Iterable<BakeryOrder> orders) {
  final sorted = orders.where((o) => o.manual && o.customerName.trim().isNotEmpty).toList()
    ..sort((a, b) {
      final c = b.deliveryDate.compareTo(a.deliveryDate);
      if (c != 0) return c;
      return (b.createdAt ?? DateTime(2000)).compareTo(a.createdAt ?? DateTime(2000));
    });
  final seen = <String>{};
  return [
    for (final o in sorted)
      if (seen.add(_plainName(o.customerName)))
        ManualCustomer(
          name: o.customerName.trim(),
          phone: o.phone,
          address: o.isPickup ? '' : o.address,
          addressNotes: o.isPickup ? '' : o.addressNotes,
          lat: o.isPickup ? null : o.lat,
          lng: o.isPickup ? null : o.lng,
        ),
  ];
}

/// Cupos del día que este pedido pasaría: (nombre del grupo, cuántas de más).
/// No se impide anotarlo (ya los horneaste), solo se avisa. [previous] son los
/// panes que ya tenía el pedido si se está cambiando (ya cuentan en [stock]).
List<(String, int)> manualOverQuota({
  required DeliveryDay day,
  DayStock? stock,
  required List<OrderItem> items,
  List<OrderItem> previous = const [],
  required List<Product> products,
}) {
  if (day.stock.isEmpty) return const [];
  final byId = {for (final p in products) p.id: p};
  final need = needByGroup(cleanManualItems(items), byId);
  final before = needByGroup(previous, byId);
  final labels = {for (final g in stockGroups(products)) g.key: g.label};
  final out = <(String, int)>[];
  for (final e in need.entries) {
    final limit = day.stock[e.key];
    if (limit == null) continue;
    final over = (stock?.used[e.key] ?? 0) - (before[e.key] ?? 0) + e.value - limit;
    if (over > 0) out.add((labels[e.key] ?? e.key, over));
  }
  return out;
}
