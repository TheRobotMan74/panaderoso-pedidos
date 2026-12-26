import 'dart:math' as math;

import 'logic/flavors.dart';
import 'logic/geo.dart' show approxCoord;
import 'logic/promos.dart';
import 'logic/shipping.dart';

/// Rol del usuario dentro de la app. "caja" es la cuenta de la tablet del
/// mercadito: solo vende en el puesto (la pone el dueño, ver functions → asignarCaja).
enum Role { cliente, dueno, caja }

Role roleFromString(String? s) => switch (s) {
      'dueno' => Role.dueno,
      'caja' => Role.caja,
      _ => Role.cliente,
    };

class AppUser {
  final String uid;
  final String name;
  final String phone;
  final String address;
  final String addressNotes;
  final Role role;

  /// Ubicación de la casa, marcada en el mapa. Null en cuentas viejas.
  final double? lat;
  final double? lng;

  /// Último pedido al que dijo "Ahora no" en la invitación a calificar
  /// (para no volver a preguntarle por ese mismo pedido).
  final String? reviewSkipped;

  /// Si tiene prendidas las notificaciones en su celular: true sí, false no,
  /// null = todavía no sabemos (no ha abierto una versión que lo revise).
  final bool? pushOk;

  /// El dueño lo bloqueó: ya no puede pedir ni escribir (lo pone el servidor).
  final bool blocked;

  /// Cuenta nueva que todavía no confirma su correo (marca del servidor; ver
  /// lib/logic/account.dart).
  final bool emailPending;

  const AppUser({
    required this.uid,
    required this.name,
    required this.phone,
    required this.address,
    this.addressNotes = '',
    this.role = Role.cliente,
    this.lat,
    this.lng,
    this.reviewSkipped,
    this.savedAddresses = const [],
    this.pushOk,
    this.blocked = false,
    this.emailPending = false,
  });

  /// Direcciones guardadas (de 1 a [maxAddresses]). La primera es la principal
  /// y siempre es la misma que address/lat/lng.
  final List<SavedAddress> savedAddresses;

  bool get hasLocation => lat != null && lng != null;

  /// Sus direcciones, la principal primero. Las cuentas de antes (que solo tienen
  /// una dirección) dan una lista con esa sola.
  List<SavedAddress> get addresses {
    final main = SavedAddress(
      id: savedAddresses.isEmpty ? 'principal' : savedAddresses.first.id,
      label: savedAddresses.isEmpty ? 'Casa' : savedAddresses.first.label,
      address: address,
      notes: addressNotes,
      lat: lat,
      lng: lng,
    );
    if (address.isEmpty && !hasLocation) return const [];
    return [main, ...savedAddresses.skip(1)].take(maxAddresses).toList();
  }

  factory AppUser.fromMap(String uid, Map<String, dynamic> m) => AppUser(
        uid: uid,
        name: m['name'] as String? ?? '',
        phone: m['phone'] as String? ?? '',
        address: m['address'] as String? ?? '',
        addressNotes: m['addressNotes'] as String? ?? '',
        role: roleFromString(m['role'] as String?),
        lat: (m['lat'] as num?)?.toDouble(),
        lng: (m['lng'] as num?)?.toDouble(),
        reviewSkipped: m['reviewSkipped'] as String?,
        pushOk: m['pushOk'] as bool?,
        blocked: m['bloqueado'] == true,
        emailPending: m['correoPorConfirmar'] == true,
        savedAddresses: [
          for (final a in (m['addresses'] as List? ?? const []))
            if (a is Map) SavedAddress.fromMap(Map<String, dynamic>.from(a)),
        ],
      );

  /// El rol no se escribe desde la app: solo se cambia en la consola de Firebase.
  Map<String, dynamic> toProfileMap() => {
        'name': name,
        'phone': phone,
        'address': address,
        'addressNotes': addressNotes,
        'lat': lat,
        'lng': lng,
      };
}

/// Hasta cuántas direcciones puede guardar un cliente.
const maxAddresses = 3;

/// Una dirección guardada del cliente ("Casa", "Trabajo"...).
class SavedAddress {
  /// Para reconocerla aunque cambie de lugar en la lista.
  final String id;
  final String label;
  final String address;
  final String notes;
  final double? lat;
  final double? lng;

  const SavedAddress({
    required this.id,
    required this.label,
    required this.address,
    this.notes = '',
    this.lat,
    this.lng,
  });

  bool get hasLocation => lat != null && lng != null;

  /// La misma dirección (mismo punto y mismo texto), para saber cuál usa un pedido.
  bool sameAs({required String address, double? lat, double? lng}) {
    bool near(double? a, double? b) => (a == null && b == null) || (a != null && b != null && (a - b).abs() < 1e-6);
    return this.address.trim() == address.trim() && near(this.lat, lat) && near(this.lng, lng);
  }

  factory SavedAddress.fromMap(Map<String, dynamic> m) => SavedAddress(
        id: m['id'] as String? ?? '',
        label: m['label'] as String? ?? '',
        address: m['address'] as String? ?? '',
        notes: m['notes'] as String? ?? '',
        lat: (m['lat'] as num?)?.toDouble(),
        lng: (m['lng'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'label': label,
        'address': address,
        'notes': notes,
        'lat': lat,
        'lng': lng,
      };
}

class Product {
  final String id;
  final String name;
  final String description;
  final double price;
  final String? imageUrl;
  final bool available;
  final int sortOrder;

  /// Grupo de masa con el que comparte cupo (por ejemplo "Masa de croissant").
  /// Vacío = tiene su propio cupo.
  final String stockGroup;

  /// Sabores que guardó el dueño (campo "sabores"). Null = nunca los tocó: las
  /// donas traen glaseado, chocolate y caramelo (ver logic/flavors.dart).
  final List<String>? savedFlavors;

  const Product({
    required this.id,
    required this.name,
    this.description = '',
    required this.price,
    this.imageUrl,
    this.available = true,
    this.sortOrder = 0,
    this.stockGroup = '',
    this.savedFlavors,
  });

  /// Sabores entre los que elige el cliente. Vacío = este pan no tiene sabores.
  List<String> get flavors => flavorsFor(name, savedFlavors);

  bool get hasFlavors => flavors.isNotEmpty;

  Product copyWith({bool? available, String? stockGroup, List<String>? flavors}) => Product(
        id: id,
        name: name,
        description: description,
        price: price,
        imageUrl: imageUrl,
        available: available ?? this.available,
        sortOrder: sortOrder,
        stockGroup: stockGroup ?? this.stockGroup,
        savedFlavors: flavors ?? savedFlavors,
      );

  factory Product.fromMap(String id, Map<String, dynamic> m) => Product(
        id: id,
        name: m['name'] as String? ?? '',
        description: m['description'] as String? ?? '',
        price: (m['price'] as num?)?.toDouble() ?? 0,
        imageUrl: m['imageUrl'] as String?,
        available: m['available'] as bool? ?? true,
        sortOrder: (m['sortOrder'] as num?)?.toInt() ?? 0,
        stockGroup: m['stockGroup'] as String? ?? '',
        savedFlavors: m['sabores'] is List ? [for (final f in m['sabores'] as List) if (f is String) f] : null,
      );

  Map<String, dynamic> toMap() => {
        'name': name,
        'description': description,
        'price': price,
        'imageUrl': imageUrl,
        'available': available,
        'sortOrder': sortOrder,
        'stockGroup': stockGroup,
        if (savedFlavors != null) 'sabores': cleanFlavors(savedFlavors!),
      };
}

/// Un día de entrega que publica el dueño, con sus horarios.
class DeliveryDay {
  /// Id del reparto (también el id del documento): la fecha AAAA-MM-DD, o la
  /// fecha con -2, -3… cuando hay varios repartos ese día. Los pedidos lo
  /// guardan en deliveryDate. La fecha sola está en [day].
  final String date;
  final bool open;

  /// Horarios de inicio, por ejemplo ["08:00", "09:00", "10:00"].
  final List<String> slots;

  /// Duración de cada horario en minutos.
  final int slotMinutes;

  /// true cuando el dueño ya empezó a repartir ese día: ya no se aceptan pedidos.
  /// No hay hora límite: se puede pedir hasta ese momento.
  final bool closed;

  /// Cupo de panes del día por grupo de masa (ver logic/stock.dart).
  /// Un grupo que no aparece no tiene límite.
  final Map<String, int> stock;

  /// Orden de entrega que el dueño acomodó a mano (ids de pedidos).
  /// Vacío = la app arma la ruta sola. No va en [toMap] para que guardar
  /// el día desde el calendario no lo borre.
  final List<String> routeOrder;

  /// Día especial: todos los pedidos se entregan en este lugar (por ejemplo FIME)
  /// y no a domicilio. Null = día normal a domicilio.
  final PickupPoint? pickup;

  /// El dueño ya avisó (o la app detectó) que llegó al punto de entrega.
  final bool arrived;

  const DeliveryDay({
    required this.date,
    required this.open,
    required this.slots,
    this.slotMinutes = 60,
    this.closed = false,
    this.stock = const {},
    this.routeOrder = const [],
    this.pickup,
    this.arrived = false,
  });

  bool get isPickup => pickup != null;

  /// Fecha AAAA-MM-DD del reparto (sin el número de reparto).
  String get day => date.length > 10 ? date.substring(0, 10) : date;

  factory DeliveryDay.fromMap(String id, Map<String, dynamic> m) => DeliveryDay(
        date: id,
        open: m['open'] as bool? ?? false,
        slots: List<String>.from(m['slots'] as List? ?? const []),
        slotMinutes: (m['slotMinutes'] as num?)?.toInt() ?? 60,
        closed: m['closed'] as bool? ?? false,
        stock: _intMap(m['stock']),
        routeOrder: List<String>.from(m['routeOrder'] as List? ?? const []),
        pickup: PickupPoint.fromMap(m['punto']),
        arrived: m['llegue'] as bool? ?? false,
      );

  Map<String, dynamic> toMap() => {
        'open': open,
        'slots': slots,
        'slotMinutes': slotMinutes,
        'closed': closed,
        'stock': stock,
        'punto': pickup?.toMap(),
      };
}

/// Lugar fijo de entrega de un día especial (FIME, una oficina…).
/// Se guarda en deliveryDays/{fecha}.punto y los frecuentes en config/puntos.
class PickupPoint {
  final String name;
  final double lat;
  final double lng;

  /// Indicaciones para encontrarte ahí ("Entrada principal, junto a la cafetería").
  final String notes;

  /// Solo en los lugares guardados (config/puntos): el cliente lo puede elegir en
  /// "Entregar en" cualquier día a domicilio, además de sus direcciones
  /// (por ejemplo "Entrega especial en Acuity"). Lo prende el dueño en Ajustes.
  final bool forCustomers;

  const PickupPoint({
    required this.name,
    required this.lat,
    required this.lng,
    this.notes = '',
    this.forCustomers = false,
  });

  static PickupPoint? fromMap(Object? v) {
    if (v is! Map) return null;
    final name = (v['name'] as String? ?? '').trim();
    final lat = v['lat'];
    final lng = v['lng'];
    if (name.isEmpty || lat is! num || lng is! num) return null;
    return PickupPoint(
      name: name,
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      notes: v['notes'] as String? ?? '',
      forCustomers: v['clientes'] == true,
    );
  }

  /// Como se guarda en el día (deliveryDays/{fecha}.punto).
  Map<String, dynamic> toMap() => {'name': name, 'lat': lat, 'lng': lng, 'notes': notes};

  /// Como se guarda en los lugares frecuentes (config/puntos.lista), con el switch.
  Map<String, dynamic> toSavedMap() => {...toMap(), if (forCustomers) 'clientes': true};

  PickupPoint copyWith({String? name, double? lat, double? lng, String? notes, bool? forCustomers}) => PickupPoint(
        name: name ?? this.name,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        notes: notes ?? this.notes,
        forCustomers: forCustomers ?? this.forCustomers,
      );

  /// Lo que se guarda como dirección del pedido.
  String get label => 'Entrega en $name';

  bool sameAs(PickupPoint o) => o.name.toLowerCase() == name.toLowerCase();
}

/// Panes ya apartados en un día, por grupo de masa (documento dayStock/{fecha}).
/// Solo lo escribe el servidor: sube con cada pedido y baja al cancelar o borrar.
class DayStock {
  final String date;
  final Map<String, int> used;

  const DayStock({required this.date, this.used = const {}});

  factory DayStock.fromMap(String id, Map<String, dynamic>? m) =>
      DayStock(date: id, used: _intMap(m?['used']));
}

Map<String, int> _intMap(Object? v) => v is Map
    ? {for (final e in v.entries) if (e.value is num) '${e.key}': (e.value as num).toInt()}
    : const {};

enum PaymentMethod { transferencia, efectivo }

enum OrderStatus { recibido, confirmado, enCamino, entregado, cancelado }

const orderStatusLabels = {
  OrderStatus.recibido: 'Recibido',
  OrderStatus.confirmado: 'Confirmado',
  OrderStatus.enCamino: 'En camino',
  OrderStatus.entregado: 'Entregado',
  OrderStatus.cancelado: 'Cancelado',
};

OrderStatus statusFromString(String? s) => OrderStatus.values
    .firstWhere((e) => e.name == s, orElse: () => OrderStatus.recibido);

class OrderItem {
  final String productId;
  final String name;
  final double price;
  final int qty;

  /// Pan regalado: 'lealtad' (tarjeta) o 'bienvenida' (primer pedido). Null = comprado.
  /// Solo lo pone el servidor (functions/index.js → hacerPedido).
  final String? gift;

  /// Cuántas de cada sabor (campo "sabores"): {"Chocolate": 2, "Caramelo": 1}.
  /// Null = ese pan no tiene sabores (o el pedido es de antes de los sabores).
  /// Si suman menos que [qty], las que faltan son "sin sabor elegido" (versiones
  /// viejas de la app). Ver logic/flavors.dart.
  final Map<String, int>? flavors;

  /// Precio normal de la pieza cuando en el mercadito se regaló o se vendió a
  /// otro precio (campo "precioLista"). Null = se cobró el precio normal.
  final double? listPrice;

  const OrderItem({
    required this.productId,
    required this.name,
    required this.price,
    required this.qty,
    this.gift,
    this.flavors,
    this.listPrice,
  });

  bool get isGift => gift != null;

  double get total => price * qty;

  /// Se vendió a un precio distinto del normal (sin contar los regalos).
  bool get specialPrice => !isGift && listPrice != null && listPrice != price;

  /// Lo que valían estas piezas a precio normal.
  double get listTotal => (listPrice ?? price) * qty;

  factory OrderItem.fromMap(Map<String, dynamic> m) => OrderItem(
        productId: m['productId'] as String? ?? '',
        name: m['name'] as String? ?? '',
        price: (m['price'] as num?)?.toDouble() ?? 0,
        qty: (m['qty'] as num?)?.toInt() ?? 0,
        gift: m['regalo'] as String?,
        flavors: m['sabores'] is Map ? _intMap(m['sabores']) : null,
        listPrice: (m['precioLista'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'name': name,
        'price': price,
        'qty': qty,
        if (flavors != null && flavors!.isNotEmpty) 'sabores': flavors,
      };

  /// Como [toMap], pero con el regalo y el precio normal: para las ventas del
  /// mercadito, que la tablet guarda directo (los pedidos los arma el servidor).
  Map<String, dynamic> toSaleMap() => {
        ...toMap(),
        if (gift != null) 'regalo': gift,
        if (listPrice != null) 'precioLista': listPrice,
      };
}

class BakeryOrder {
  final String id;
  final String customerId;
  final String customerName;
  final String phone;
  final String address;
  final String addressNotes;
  final List<OrderItem> items;
  final String deliveryDate;
  final String slot;
  final PaymentMethod paymentMethod;
  final String? paymentProofPath;
  final bool paymentVerified;
  final bool cashCollected;
  final OrderStatus status;
  final int shippingFee;
  final String notes;
  final DateTime? createdAt;

  /// Ubicación de entrega (copiada del perfil al pedir).
  final double? lat;
  final double? lng;

  /// Ya se le avisó al cliente que el repartidor está cerca.
  final bool nearNotified;

  /// Si el dueño movió el día de entrega: de qué día y horario venía.
  final String? movedFromDate;
  final String? movedFromSlot;

  /// Piezas compradas (todas; con esto se cobra el envío). Solo lo traen los
  /// pedidos hechos desde que salió la promoción (null en los de antes), así que
  /// también marca qué pedidos cuentan para la tarjeta. Qué panes suman se ve en
  /// lib/logic/promos.dart (countsForLoyalty).
  final int? loyaltyPieces;
  /// Duración del horario en minutos (la pone el servidor al pedir o mover; antes siempre era 60).
  final int slotMinutes;
  final int movedFromMinutes;

  /// Nombre del lugar si el pedido es de un día especial (entrega en un punto,
  /// no a domicilio). Lo pone el servidor. Null = a domicilio.
  final String? pickupName;

  /// Ya se le avisó al cliente que el repartidor llegó al punto.
  final bool arrivalNotified;

  /// Pedido que anotó el dueño a mano (alguien que le pidió por WhatsApp o en
  /// persona y no tiene la app). No tiene cuenta (customerId vacío): no le
  /// llegan avisos y no suma a la tarjeta de lealtad. Ver logic/manual_orders.dart.
  final bool manual;

  /// Lo que se pagó con saldo a favor (lo pone el servidor al pedir). El cliente
  /// paga [toPay] = [total] - esto. Ver logic/credit.dart.
  final double creditUsed;

  /// Lo que se le regresó a su saldo al cancelarse (o 0).
  final double creditReturned;

  const BakeryOrder({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.phone,
    required this.address,
    this.addressNotes = '',
    required this.items,
    required this.deliveryDate,
    required this.slot,
    required this.paymentMethod,
    this.paymentProofPath,
    this.paymentVerified = false,
    this.cashCollected = false,
    this.status = OrderStatus.recibido,
    this.shippingFee = 0,
    this.notes = '',
    this.createdAt,
    this.lat,
    this.lng,
    this.nearNotified = false,
    this.movedFromDate,
    this.movedFromSlot,
    this.loyaltyPieces,
    this.slotMinutes = 60,
    this.movedFromMinutes = 60,
    this.pickupName,
    this.arrivalNotified = false,
    this.manual = false,
    this.creditUsed = 0,
    this.creditReturned = 0,
  });

  bool get isPickup => pickupName != null && pickupName!.isNotEmpty;

  bool get wasMoved => movedFromDate != null;

  bool get hasLocation => lat != null && lng != null;

  /// Pendiente de entregar (ni entregado ni cancelado).
  bool get isPending => status != OrderStatus.entregado && status != OrderStatus.cancelado;

  /// Todas las piezas que hay que hornear y llevar (con las regaladas).
  int get pieces => items.fold(0, (s, i) => s + i.qty);

  /// Piezas que el cliente compró (sin las regaladas).
  int get paidPieces => items.where((i) => !i.isGift).fold(0, (s, i) => s + i.qty);

  /// Piezas regaladas de un tipo ([giftLoyalty] o [giftWelcome]), o de todos si es null.
  int giftCount([String? kind]) => items
      .where((i) => i.isGift && (kind == null || i.gift == kind))
      .fold(0, (s, i) => s + i.qty);
  double get subtotal => items.fold(0.0, (s, i) => s + i.total);
  /// Lo que vale el pedido (pan + envío), con lo pagado con saldo a favor.
  double get total => subtotal + shippingFee;

  /// Lo que el cliente paga (o pagó): el total menos su saldo a favor.
  double get toPay => math.max(0, total - creditUsed);

  /// Su saldo a favor cubrió todo: no hay nada que cobrar.
  bool get paidWithCredit => creditUsed > 0 && toPay < 0.01;

  factory BakeryOrder.fromMap(String id, Map<String, dynamic> m) => BakeryOrder(
        id: id,
        customerId: m['customerId'] as String? ?? '',
        customerName: m['customerName'] as String? ?? '',
        phone: m['phone'] as String? ?? '',
        address: m['address'] as String? ?? '',
        addressNotes: m['addressNotes'] as String? ?? '',
        items: (m['items'] as List? ?? const [])
            .map((e) => OrderItem.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList(),
        deliveryDate: m['deliveryDate'] as String? ?? '',
        slot: m['slot'] as String? ?? '',
        paymentMethod: m['paymentMethod'] == 'efectivo'
            ? PaymentMethod.efectivo
            : PaymentMethod.transferencia,
        paymentProofPath: m['paymentProofPath'] as String?,
        paymentVerified: m['paymentVerified'] as bool? ?? false,
        cashCollected: m['cashCollected'] as bool? ?? false,
        status: statusFromString(m['status'] as String?),
        shippingFee: (m['shippingFee'] as num?)?.toInt() ?? 0,
        notes: m['notes'] as String? ?? '',
        createdAt: _toDate(m['createdAt']),
        lat: (m['lat'] as num?)?.toDouble(),
        lng: (m['lng'] as num?)?.toDouble(),
        nearNotified: m['nearNotified'] as bool? ?? false,
        movedFromDate: (m['movedFrom'] as Map?)?['date'] as String?,
        movedFromSlot: (m['movedFrom'] as Map?)?['slot'] as String?,
        loyaltyPieces: (m['lealtadPiezas'] as num?)?.toInt(),
        slotMinutes: (m['slotMinutes'] as num?)?.toInt() ?? 60,
        movedFromMinutes: ((m['movedFrom'] as Map?)?['slotMinutes'] as num?)?.toInt() ?? 60,
        pickupName: m['puntoEntrega'] as String?,
        arrivalNotified: m['llegadaAvisada'] as bool? ?? false,
        manual: m['manual'] as bool? ?? false,
        creditUsed: (m['saldoUsado'] as num?)?.toDouble() ?? 0,
        creditReturned: (m['saldoDevuelto'] as num?)?.toDouble() ?? 0,
      );

  /// Datos que escribe el cliente al crear el pedido.
  Map<String, dynamic> toNewOrderMap() => {
        'customerId': customerId,
        'customerName': customerName,
        'phone': phone,
        'address': address,
        'addressNotes': addressNotes,
        'items': items.map((i) => i.toMap()).toList(),
        'pieces': pieces,
        'subtotal': subtotal,
        'shippingFee': shippingFee,
        'total': total,
        'deliveryDate': deliveryDate,
        'slot': slot,
        'paymentMethod': paymentMethod.name,
        'paymentProofPath': paymentProofPath,
        'paymentVerified': false,
        'cashCollected': false,
        'status': OrderStatus.recibido.name,
        'notes': notes,
        'lat': lat,
        'lng': lng,
        'nearNotified': false,
      };
}

/// Configuración general que edita el dueño.
class AppConfig {
  final String bankName;
  final String clabe;
  final String accountHolder;

  /// WhatsApp de la panadería (10 dígitos). Vacío = no se muestra el botón.
  final String whatsapp;

  /// Nombre que sale en "Contacto" al final del menú de los clientes.
  /// Vacío = el de siempre (ver contact_card.dart).
  final String contactName;
  final ShippingRules shipping;

  /// A cuántos metros del domicilio se le avisa al cliente que ya va a llegar.
  final int nearAlertMeters;

  /// Punto de salida del reparto (tu casa o la panadería). En lo del dueño
  /// (Repo.ownerConfig) es el exacto, para ordenar la ruta; en lo del cliente es
  /// uno aproximado, que es con el que se calcula el envío aquí y en el servidor.
  final double? baseLat;
  final double? baseLng;

  /// true = al terminar regresas al punto de salida (la ruta lo toma en cuenta).
  final bool routeReturn;

  /// Tarjeta de lealtad y pan de bienvenida.
  final PromoRules promos;

  /// Para el tiempo estimado de llegada que ve el cliente:
  /// velocidad promedio en la ciudad (km/h) y minutos que tardas en cada entrega.
  final double etaSpeedKmh;
  final double etaStopMinutes;

  /// true = para pedir hay que tener la app al día (la versión más nueva). El
  /// servidor también lo revisa (functions/index.js → faltaActualizar). Se apaga en
  /// Ajustes solo si algo falla y los clientes no pueden actualizar.
  final bool forceUpdate;

  const AppConfig({
    this.bankName = '',
    this.clabe = '',
    this.accountHolder = '',
    this.whatsapp = '',
    this.contactName = '',
    this.shipping = const ShippingRules(),
    this.nearAlertMeters = 1000,
    this.baseLat,
    this.baseLng,
    this.routeReturn = true,
    this.promos = const PromoRules(),
    this.etaSpeedKmh = 25,
    this.etaStopMinutes = 4,
    this.forceUpdate = true,
  });

  /// [m] es config/app. [start] es config/salida (el punto de salida exacto, que
  /// solo puede leer el dueño); sin él queda el aproximado de config/app.
  factory AppConfig.fromMap(Map<String, dynamic>? m, {Map<String, dynamic>? start}) => AppConfig(
        bankName: m?['bankName'] as String? ?? '',
        clabe: m?['clabe'] as String? ?? '',
        accountHolder: m?['accountHolder'] as String? ?? '',
        whatsapp: m?['whatsapp'] as String? ?? '',
        contactName: m?['contactName'] as String? ?? '',
        shipping: ShippingRules.fromMap(
            m?['shipping'] == null ? null : Map<String, dynamic>.from(m!['shipping'] as Map)),
        nearAlertMeters: (m?['nearAlertMeters'] as num?)?.toInt() ?? 1000,
        baseLat: ((start?['lat'] ?? m?['baseLat']) as num?)?.toDouble(),
        baseLng: ((start?['lng'] ?? m?['baseLng']) as num?)?.toDouble(),
        routeReturn: m?['routeReturn'] as bool? ?? true,
        promos: PromoRules.fromMap(
            m?['promos'] == null ? null : Map<String, dynamic>.from(m!['promos'] as Map)),
        etaSpeedKmh: (m?['etaSpeedKmh'] as num?)?.toDouble() ?? 25,
        etaStopMinutes: (m?['etaStopMinutes'] as num?)?.toDouble() ?? 4,
        forceUpdate: m?['forzarActualizar'] as bool? ?? true,
      );

  /// Lo que se guarda en config/app, que leen todas las cuentas: el punto de salida
  /// va aproximado (el exacto se guarda aparte, ver Repo.saveConfig).
  Map<String, dynamic> toMap() => {
        'bankName': bankName,
        'clabe': clabe,
        'accountHolder': accountHolder,
        'whatsapp': whatsapp,
        'contactName': contactName,
        'shipping': shipping.toMap(),
        'nearAlertMeters': nearAlertMeters,
        'baseLat': baseLat == null ? null : approxCoord(baseLat!),
        'baseLng': baseLng == null ? null : approxCoord(baseLng!),
        'routeReturn': routeReturn,
        'promos': promos.toMap(),
        'etaSpeedKmh': etaSpeedKmh,
        'etaStopMinutes': etaStopMinutes,
        'forzarActualizar': forceUpdate,
      };
}

/// Ubicación en vivo del repartidor (documento tracking/current).
class TrackingInfo {
  final bool active;
  final double? lat;
  final double? lng;
  final DateTime? updatedAt;

  /// Día del reparto (AAAA-MM-DD).
  final String date;

  /// Clientes con pedido pendiente ese día: solo ellos pueden ver el mapa.
  final List<String> viewers;

  /// Cuántas entregas faltan antes de la de cada cliente (por uid), según el
  /// orden de la ruta del dueño. 0 = es el siguiente.
  final Map<String, int> ahead;

  /// Minutos estimados para llegar con cada cliente (por uid), calculados en el
  /// celular del dueño a la hora [etaAt].
  final Map<String, int> eta;
  final DateTime? etaAt;

  const TrackingInfo({
    this.active = false,
    this.lat,
    this.lng,
    this.updatedAt,
    this.date = '',
    this.viewers = const [],
    this.ahead = const {},
    this.eta = const {},
    this.etaAt,
  });

  bool get hasPosition => lat != null && lng != null;

  factory TrackingInfo.fromMap(Map<String, dynamic>? m) => TrackingInfo(
        active: m?['active'] as bool? ?? false,
        lat: (m?['lat'] as num?)?.toDouble(),
        lng: (m?['lng'] as num?)?.toDouble(),
        updatedAt: _toDate(m?['updatedAt']),
        date: m?['date'] as String? ?? '',
        viewers: List<String>.from(m?['viewers'] as List? ?? const []),
        ahead: _intMap(m?['ahead']),
        eta: _intMap(m?['eta']),
        etaAt: _toDate(m?['etaAt']),
      );
}

/// Reseña de un pedido entregado. Una por pedido: el id del documento es el del pedido.
class Review {
  final String orderId;
  final String customerId;
  final String customerName;

  /// De 1 a 5 estrellas.
  final int rating;
  final String comment;

  /// Foto del pan en Storage (`review-photos/<uid>/...`). Null = sin foto.
  final String? photoPath;

  /// Lo que pidió, para que el dueño sepa de qué habla ("2 × Chocolatín").
  final List<String> items;
  final String deliveryDate;
  final DateTime? createdAt;

  /// Ya la vio el dueño (para el numerito del panel).
  final bool seen;

  /// El dueño la escogió para que la vean los demás clientes.
  final bool featured;

  const Review({
    required this.orderId,
    required this.customerId,
    required this.customerName,
    required this.rating,
    this.comment = '',
    this.photoPath,
    this.items = const [],
    this.deliveryDate = '',
    this.createdAt,
    this.seen = false,
    this.featured = false,
  });

  factory Review.fromMap(String id, Map<String, dynamic> m) => Review(
        orderId: id,
        customerId: m['customerId'] as String? ?? '',
        customerName: m['customerName'] as String? ?? '',
        rating: ((m['rating'] as num?)?.toInt() ?? 5).clamp(1, 5),
        comment: m['comment'] as String? ?? '',
        photoPath: m['photoPath'] as String?,
        items: List<String>.from(m['items'] as List? ?? const []),
        deliveryDate: m['deliveryDate'] as String? ?? '',
        createdAt: _toDate(m['createdAt']),
        seen: m['seen'] as bool? ?? false,
        featured: m['featured'] as bool? ?? false,
      );

  /// Lo que escribe el cliente. [createdAt] lo pone el servidor.
  Map<String, dynamic> toCustomerMap() => {
        'customerId': customerId,
        'customerName': customerName,
        'rating': rating,
        'comment': comment,
        'photoPath': photoPath,
        'items': items,
        'deliveryDate': deliveryDate,
        'seen': false,
        'featured': false,
      };
}

/// Idea de pan nuevo que manda un cliente.
class Suggestion {
  final String id;
  final String customerId;
  final String customerName;
  final String text;
  final DateTime? createdAt;
  final bool seen;

  /// El dueño le dio "Me gusta la idea": el cliente lo ve en su app.
  final bool liked;

  const Suggestion({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.text,
    this.createdAt,
    this.seen = false,
    this.liked = false,
  });

  factory Suggestion.fromMap(String id, Map<String, dynamic> m) => Suggestion(
        id: id,
        customerId: m['customerId'] as String? ?? '',
        customerName: m['customerName'] as String? ?? '',
        text: m['text'] as String? ?? '',
        createdAt: _toDate(m['createdAt']),
        seen: m['seen'] as bool? ?? false,
        liked: m['liked'] as bool? ?? false,
      );
}

/// Firestore entrega Timestamp; aquí se acepta cualquier cosa con toDate().
DateTime? _toDate(Object? v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  try {
    return (v as dynamic).toDate() as DateTime;
  } catch (_) {
    return null;
  }
}

/// Un cliente sugiere un día y una hora aproximada para que se abra entrega
/// (cuando no hay días abiertos o ninguno le acomoda). Una por cliente por día:
/// el id es `<uid>_<fecha>`, así que si la vuelve a mandar se actualiza.
/// En qué quedó un día que pidió el cliente. Lo pone el servidor cuando el dueño
/// contesta (functions/index.js → responderDiaPedido).
enum DayRequestState {
  /// Todavía no le contestan.
  esperando,

  /// El dueño abrió el día y su pedido se hizo solo ([DayRequest.orderId]).
  pedido,

  /// El dueño dijo que ese día no habrá pan.
  rechazada,

  /// Abrieron el día pero su pedido no se pudo hacer solo ([DayRequest.reason]).
  fallo,
}

/// Lo que el cliente deja listo al pedir un día que no está abierto: con esto su
/// pedido se hace solo si el dueño abre ese día (campo "pedido").
class DayRequestOrder {
  /// El pan, con sus sabores. Nombre y precio son los de cuando lo pidió (para
  /// enseñarle un total aproximado); el servidor usa los del menú al hacer el pedido.
  final List<OrderItem> items;
  final PaymentMethod payment;

  /// La dirección que eligió (vacía si es en un punto de entrega).
  final String addressId;
  final String address;
  final String addressNotes;
  final double? lat;
  final double? lng;

  const DayRequestOrder({
    required this.items,
    this.payment = PaymentMethod.transferencia,
    this.addressId = '',
    this.address = '',
    this.addressNotes = '',
    this.lat,
    this.lng,
  });

  int get pieces => items.fold(0, (a, i) => a + i.qty);

  /// El pan a los precios de cuando lo pidió.
  double get subtotal => items.fold(0.0, (a, i) => a + i.total);

  static DayRequestOrder? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final items = [
      for (final i in (m['items'] as List? ?? const []))
        if (i is Map) OrderItem.fromMap(Map<String, dynamic>.from(i)),
    ];
    if (items.isEmpty) return null;
    return DayRequestOrder(
      items: items,
      payment: m['paymentMethod'] == 'efectivo' ? PaymentMethod.efectivo : PaymentMethod.transferencia,
      addressId: m['addressId'] as String? ?? '',
      address: m['address'] as String? ?? '',
      addressNotes: m['addressNotes'] as String? ?? '',
      lat: (m['lat'] as num?)?.toDouble(),
      lng: (m['lng'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toMap() => {
        'items': items.map((i) => i.toMap()).toList(),
        'paymentMethod': payment.name,
        'addressId': addressId,
        'address': address,
        'addressNotes': addressNotes,
        'lat': lat,
        'lng': lng,
      };
}

class DayRequest {
  final String id;
  final String customerId;
  final String customerName;

  /// AAAA-MM-DD.
  final String date;

  /// Franja aproximada (ver requestBands en logic/day_requests.dart).
  final String band;

  /// Dónde lo quiere: '' = a su domicilio; si no, el nombre de un lugar (FIME, Acuity…).
  final String place;

  /// Qué pan y cuántas piezas le gustaría (nombre → piezas). Puede ir vacío.
  final Map<String, int> items;
  final String note;
  final DateTime? createdAt;
  final bool seen;

  /// El dueño ya le avisó que abrió ese día (o ya le contestó).
  final bool notified;

  /// Lo que dejó listo para que su pedido se haga solo. Null = solo sugirió (versión
  /// vieja de la app): cuando abran el día le llega aviso y él pide.
  final DayRequestOrder? order;

  /// En qué quedó (lo pone el servidor).
  final DayRequestState state;

  /// El pedido que se hizo solo (con [state] = pedido).
  final String? orderId;

  /// Por qué no se pudo hacer su pedido (con [state] = fallo).
  final String reason;

  const DayRequest({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.date,
    required this.band,
    this.place = '',
    this.items = const {},
    this.note = '',
    this.createdAt,
    this.seen = false,
    this.notified = false,
    this.order,
    this.state = DayRequestState.esperando,
    this.orderId,
    this.reason = '',
  });

  static String idFor(String uid, String date) => '${uid}_$date';

  int get pieces => items.values.fold(0, (a, b) => a + b);

  /// Ya le contestaron (pedido hecho, no habrá pan o no se pudo).
  bool get answered => state != DayRequestState.esperando;

  /// Su pedido se hace solo cuando el dueño dice que sí (y todavía no le contestan).
  bool get autoOrder => order != null && !answered;

  factory DayRequest.fromMap(String id, Map<String, dynamic> m) => DayRequest(
        id: id,
        customerId: m['customerId'] as String? ?? '',
        customerName: m['customerName'] as String? ?? '',
        date: m['date'] as String? ?? '',
        band: m['band'] as String? ?? '',
        place: m['place'] as String? ?? '',
        items: _intMap(m['items']),
        note: m['note'] as String? ?? '',
        createdAt: _toDate(m['createdAt']),
        seen: m['seen'] as bool? ?? false,
        notified: m['notified'] as bool? ?? false,
        order: DayRequestOrder.fromMap(m['pedido']),
        state: switch (m['estado']) {
          'pedido' => DayRequestState.pedido,
          'rechazada' => DayRequestState.rechazada,
          'fallo' => DayRequestState.fallo,
          _ => DayRequestState.esperando,
        },
        orderId: m['orderId'] as String?,
        reason: m['motivo'] as String? ?? '',
      );

  /// Lo que guarda el cliente (createdAt lo pone el servidor; estado, orderId y
  /// motivo también, al contestar el dueño).
  Map<String, dynamic> toMap() => {
        'customerId': customerId,
        'customerName': customerName,
        'date': date,
        'band': band,
        'place': place,
        'items': items,
        'note': note,
        'seen': false,
        'notified': false,
        if (order != null) 'pedido': order!.toMap(),
      };
}

/// Un pan que llevas al mercadito (copia del catálogo al abrir, con su precio
/// de ese día): así la tablet puede vender aunque se quede sin señal.
class MarketItem {
  final String productId;
  final String name;
  final double price;
  final String? imageUrl;

  /// Cuántas piezas llevas. En los panes con sabores es la suma de [flavors].
  final int qty;

  /// Cuántas de cada sabor llevas (campo "sabores"). Null = pan sin sabores.
  final Map<String, int>? flavors;

  const MarketItem({
    required this.productId,
    required this.name,
    required this.price,
    this.imageUrl,
    required this.qty,
    this.flavors,
  });

  bool get hasFlavors => flavors != null;

  factory MarketItem.fromMap(Map<String, dynamic> m) => MarketItem(
        productId: m['productId'] as String? ?? '',
        name: m['name'] as String? ?? '',
        price: (m['price'] as num?)?.toDouble() ?? 0,
        imageUrl: m['imageUrl'] as String?,
        qty: (m['qty'] as num?)?.toInt() ?? 0,
        flavors: m['sabores'] is Map ? _intMap(m['sabores']) : null,
      );

  Map<String, dynamic> toMap() => {
        'productId': productId,
        'name': name,
        'price': price,
        'imageUrl': imageUrl,
        'qty': qty,
        if (flavors != null) 'sabores': flavors,
      };
}

/// Algo que solo se vende en el mercadito, como el café. No está en el catálogo
/// (products), así que los clientes nunca lo ven en los pedidos a domicilio.
/// La lista se guarda en config/mercadito (campo "extras").
class MarketExtra {
  final String id;
  final String name;
  final double price;
  const MarketExtra({required this.id, required this.name, required this.price});

  MarketExtra copyWith({String? name, double? price}) =>
      MarketExtra(id: id, name: name ?? this.name, price: price ?? this.price);

  /// Null si el renglón guardado no sirve (sin id o sin nombre).
  static MarketExtra? fromMap(Object? m) {
    if (m is! Map) return null;
    final id = m['id'], name = m['name'], price = m['price'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) return null;
    return MarketExtra(id: id, name: name.trim(), price: price is num ? price.toDouble() : 0);
  }

  Map<String, dynamic> toMap() => {'id': id, 'name': name, 'price': price};
}

/// Un mercadito (documento markets/{id}): el dueño lo abre con lo que lleva y
/// lo cierra al terminar. Las ventas van aparte, en marketSales.
class Market {
  final String id;

  /// Fecha AAAA-MM-DD.
  final String date;

  /// Dónde se pone el puesto ("Mercadito Cumbres"). Puede ir vacío.
  final String place;
  final bool open;
  final List<MarketItem> items;
  final DateTime? openedAt;
  final DateTime? closedAt;

  const Market({
    required this.id,
    required this.date,
    this.place = '',
    this.open = true,
    this.items = const [],
    this.openedAt,
    this.closedAt,
  });

  /// "Mercadito Cumbres", o "Mercadito" si no le pusiste lugar.
  String get title => place.trim().isEmpty ? 'Mercadito' : place.trim();

  int get pieces => items.fold(0, (s, i) => s + i.qty);

  factory Market.fromMap(String id, Map<String, dynamic> m) => Market(
        id: id,
        date: m['date'] as String? ?? '',
        place: m['place'] as String? ?? '',
        open: m['open'] as bool? ?? false,
        items: [
          for (final e in (m['items'] as List? ?? const []))
            if (e is Map) MarketItem.fromMap(Map<String, dynamic>.from(e)),
        ],
        openedAt: _toDate(m['openedAt']),
        closedAt: _toDate(m['closedAt']),
      );
}

enum MarketPay { efectivo, transferencia }

/// Una venta del mercadito (documento marketSales/{id}). La guarda la tablet
/// directo en Firestore, sin pasar por el servidor: si no hay señal, se queda
/// en la tablet y se sube sola cuando vuelve.
class MarketSale {
  final String id;
  final String marketId;
  final String date;

  /// Mismo formato que los pedidos: un renglón por pan, con sus sabores.
  final List<OrderItem> items;
  final double total;
  final MarketPay pay;

  /// Con cuánto pagó (efectivo). Null = pagó exacto o con transferencia.
  final double? received;

  /// Hora de la venta (la de la tablet: así sale bien aunque se suba después).
  final DateTime? at;
  final bool cancelled;

  /// Todavía no llega al servidor (la tablet está sin señal).
  final bool pending;

  const MarketSale({
    required this.id,
    required this.marketId,
    required this.date,
    required this.items,
    required this.total,
    this.pay = MarketPay.efectivo,
    this.received,
    this.at,
    this.cancelled = false,
    this.pending = false,
  });

  int get pieces => items.fold(0, (s, i) => s + i.qty);

  /// Piezas que se regalaron en esta venta.
  int get gifts => items.where((i) => i.isGift).fold(0, (s, i) => s + i.qty);

  /// Todo fue regalo (no se cobró nada).
  bool get isGift => items.isNotEmpty && items.every((i) => i.isGift);

  /// Algo se regaló o se dio a otro precio.
  bool get special => items.any((i) => i.isGift || i.specialPrice);

  double? get change => received == null ? null : received! - total;

  factory MarketSale.fromMap(String id, Map<String, dynamic> m, {bool pending = false}) => MarketSale(
        id: id,
        marketId: m['marketId'] as String? ?? '',
        date: m['date'] as String? ?? '',
        items: [
          for (final e in (m['items'] as List? ?? const []))
            if (e is Map) OrderItem.fromMap(Map<String, dynamic>.from(e)),
        ],
        total: (m['total'] as num?)?.toDouble() ?? 0,
        pay: m['paymentMethod'] == 'transferencia' ? MarketPay.transferencia : MarketPay.efectivo,
        received: (m['received'] as num?)?.toDouble(),
        at: _toDate(m['at']) ?? _toDate(m['createdAt']),
        cancelled: m['cancelled'] as bool? ?? false,
        pending: pending,
      );
}

/// Chat directo cliente ↔ dueño: una conversación por cliente (`chats/<uid del cliente>`).
/// El resumen (último mensaje, cuántos sin leer) lo escribe el servidor cada vez
/// que llega un mensaje (functions/index.js → avisoMensajeChat). Cada lado solo
/// marca "ya lo leí".
class ChatThread {
  /// Es el uid del cliente.
  final String customerId;
  final String customerName;
  final String phone;
  final String lastText;

  /// true = el último mensaje lo mandó el dueño.
  final bool lastFromOwner;
  final DateTime? lastAt;

  /// Mensajes del cliente que el dueño no ha visto, y al revés.
  final int unreadOwner;
  final int unreadCustomer;

  /// Hasta cuándo leyó cada quien (para el "Visto").
  final DateTime? ownerReadAt;
  final DateTime? customerReadAt;

  /// Mensajes seguidos del cliente sin que el dueño le conteste (máximo
  /// [maxChatStreak] en lib/logic/account.dart; lo revisan las reglas).
  final int customerStreak;

  /// El dueño bloqueó a este cliente.
  final bool blocked;

  const ChatThread({
    required this.customerId,
    this.customerName = '',
    this.phone = '',
    this.lastText = '',
    this.lastFromOwner = false,
    this.lastAt,
    this.unreadOwner = 0,
    this.unreadCustomer = 0,
    this.ownerReadAt,
    this.customerReadAt,
    this.customerStreak = 0,
    this.blocked = false,
  });

  factory ChatThread.fromMap(String id, Map<String, dynamic> m) => ChatThread(
        customerId: id,
        customerName: m['customerName'] as String? ?? '',
        phone: m['phone'] as String? ?? '',
        lastText: m['lastText'] as String? ?? '',
        lastFromOwner: m['lastFrom'] == 'dueno',
        lastAt: _toDate(m['lastAt']),
        unreadOwner: (m['unreadOwner'] as num?)?.toInt() ?? 0,
        unreadCustomer: (m['unreadCustomer'] as num?)?.toInt() ?? 0,
        ownerReadAt: _toDate(m['ownerReadAt']),
        customerReadAt: _toDate(m['customerReadAt']),
        customerStreak: (m['seguidos'] as num?)?.toInt() ?? 0,
        blocked: m['bloqueado'] == true,
      );
}

/// Un mensaje del chat (`chats/<uid>/messages/<id>`). Nadie lo cambia ni lo borra:
/// así queda todo el historial.
class ChatMessage {
  final String id;

  /// true = lo mandó el dueño; false = el cliente.
  final bool fromOwner;
  final String text;

  /// Hora del servidor. Null mientras no se ha subido (sin señal).
  final DateTime? at;

  /// Todavía está en el celular, esperando señal para subirse.
  final bool pending;

  /// Si es respuesta a otro mensaje: cuál y un pedacito de lo que decía (la cita de arriba).
  final ChatReply? replyTo;

  const ChatMessage({
    required this.id,
    required this.fromOwner,
    required this.text,
    this.at,
    this.pending = false,
    this.replyTo,
  });

  factory ChatMessage.fromMap(String id, Map<String, dynamic> m, {bool pending = false}) => ChatMessage(
        id: id,
        fromOwner: m['from'] == 'dueno',
        text: m['text'] as String? ?? '',
        at: _toDate(m['at']),
        pending: pending,
        replyTo: ChatReply.fromMap(m['replyTo']),
      );
}

/// La cita de un mensaje que se está contestando (`replyTo` en el mensaje nuevo).
/// Se guarda una copia del texto para que se vea aunque el original sea muy viejo.
class ChatReply {
  /// Id del mensaje original (para ir hasta él al tocar la cita).
  final String id;

  /// true = el original lo mandó el dueño.
  final bool fromOwner;

  /// Pedacito del texto original (hasta 200 letras).
  final String text;

  const ChatReply({required this.id, required this.fromOwner, required this.text});

  static ChatReply? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return ChatReply(id: id, fromOwner: raw['from'] == 'dueno', text: raw['text'] as String? ?? '');
  }

  Map<String, dynamic> toMap() => {'id': id, 'from': fromOwner ? 'dueno' : 'cliente', 'text': text};
}
