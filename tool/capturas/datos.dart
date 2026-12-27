// Datos de ejemplo para las fotos de la App Store (ver main.dart). NO va en la app real.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:panaderoso_pedidos/logic/credit.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/services/repo.dart';

/// Un valor que cambia y avisa a todos los que lo escuchan (como un documento de Firestore).
class Live<T> {
  T _value;
  final _subs = <MultiStreamController<T>>[];
  Live(this._value);
  T get value => _value;
  set value(T v) {
    _value = v;
    for (final c in [..._subs]) {
      c.add(v);
    }
  }

  Stream<T> get stream => Stream<T>.multi((c) {
    c.add(_value);
    _subs.add(c);
    c.onCancel = () => _subs.remove(c);
  });
}

DateTime demoNow() => DateTime.now();

class DemoData {
  static String scene = 'menu';
}

const homeLat = 25.6905;
const homeLng = -100.3355;
const baseLat = 25.7202;
const baseLng = -100.3120;

final demoUser = Live<AppUser?>(
  AppUser.fromMap('lupita', {
    'name': 'Lupita Garza',
    'phone': '81 1234 5678',
    'address': 'Calle Encino 214, Las Lomas, Monterrey',
    'addressNotes': 'Portón café, tocar el timbre',
    'lat': homeLat,
    'lng': homeLng,
    'pushOk': true,
    'addresses': [
      {
        'id': 'principal',
        'label': 'Casa',
        'address': 'Calle Encino 214, Las Lomas, Monterrey',
        'notes': 'Portón café, tocar el timbre',
        'lat': homeLat,
        'lng': homeLng,
      },
      {
        'id': 'trabajo',
        'label': 'Trabajo',
        'address': 'Av. Constitución 1500, Centro, Monterrey',
        'notes': 'Recepción, piso 3',
        'lat': 25.6688,
        'lng': -100.3045,
      },
    ],
  }),
);

final demoProducts = <Product>[
  Product.fromMap('choco', {
    'name': 'Chocolatín',
    'description': 'Hojaldre de mantequilla con barra de chocolate',
    'price': 35,
    'sortOrder': 0,
    'stockGroup': 'Masa de croissant',
  }),
  Product.fromMap('jyq', {
    'name': 'Croissant de jamón y queso',
    'description': 'Recién horneado, jamón de pierna y queso manchego',
    'price': 45,
    'sortOrder': 1,
    'stockGroup': 'Masa de croissant',
  }),
  Product.fromMap('pizza', {
    'name': 'Croissant de pizza',
    'description': 'Salsa de tomate, queso y pepperoni',
    'price': 45,
    'sortOrder': 2,
    'stockGroup': 'Masa de croissant',
  }),
  Product.fromMap('donas', {
    'name': 'Donas',
    'description': 'Esponjositas: glaseado, chocolate o caramelo',
    'price': 25,
    'sortOrder': 3,
  }),
];

/// Cambia los panes de ejemplo por los de verdad (los mismos que ve cualquiera en "Ver el menú sin
/// cuenta"), para que las fotos salgan con el pan de la panadería. Sin internet se quedan los de ejemplo.
Future<void> cargaPanes() async {
  try {
    final cliente = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final r = await (await cliente.getUrl(
      Uri.parse(
        'https://firestore.googleapis.com/v1/projects/panaderoso/databases/(default)/documents/products?pageSize=50',
      ),
    )).close();
    final datos = jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
    final panes = [
      for (final d in datos['documents'] as List)
        () {
          final campos = (d['fields'] as Map<String, dynamic>).map((k, v) => MapEntry(k, _valor(v as Map)));
          final nombre = '${campos['name']}'.toLowerCase();
          // Los pedidos de ejemplo usan estos nombres cortos.
          final id = switch (nombre) {
            _ when nombre.contains('chocolat') => 'choco',
            _ when nombre.contains('jam') => 'jyq',
            _ when nombre.contains('pizza') => 'pizza',
            _ when nombre.contains('dona') => 'donas',
            _ => '${d['name']}'.split('/').last,
          };
          return Product.fromMap(id, campos);
        }(),
    ].where((p) => p.available).toList()..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    if ({'choco', 'jyq', 'pizza', 'donas'}.difference({for (final p in panes) p.id}).isEmpty) {
      demoProducts
        ..clear()
        ..addAll(panes);
    }
  } catch (e) {
    // ignore: avoid_print
    print('Se quedan los panes de ejemplo: $e');
  }
}

/// Un valor como lo manda Firestore por internet: {"stringValue": "Dona"}, {"integerValue": "3"}...
Object? _valor(Map v) => switch (v.keys.first) {
  'integerValue' => int.parse('${v['integerValue']}'),
  'arrayValue' => [for (final x in (v['arrayValue'] as Map)['values'] as List? ?? const []) _valor(x as Map)],
  'mapValue' => ((v['mapValue'] as Map)['fields'] as Map? ?? const {}).map(
    (k, x) => MapEntry('$k', _valor(x as Map)),
  ),
  'nullValue' => null,
  _ => v.values.first,
};

String _key(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String dayFromToday(int n) {
  final t = demoNow();
  return _key(DateTime(t.year, t.month, t.day + n));
}

List<DeliveryDay> demoDays() {
  final days = <DeliveryDay>[];
  if (DemoData.scene == 'mapa') {
    days.add(DeliveryDay(date: dayFromToday(0), open: true, closed: true, slots: const ['11:00', '12:00']));
  }
  days.add(
    DeliveryDay(
      date: dayFromToday(1),
      open: true,
      slots: const ['08:00', '09:00', '10:00', '11:00'],
      stock: const {'Masa de croissant': 40},
    ),
  );
  days.add(
    DeliveryDay(
      date: dayFromToday(3),
      open: true,
      slots: const ['08:00', '09:00', '10:00', '17:00', '18:00'],
    ),
  );
  days.add(DeliveryDay(date: dayFromToday(5), open: true, slots: const ['09:00', '10:00', '11:00']));
  return days;
}

AppConfig demoConfig() => AppConfig.fromMap({
  'bankName': 'Tu banco',
  'clabe': 'XXXX XXXX XXXX XXXX XX',
  'accountHolder': 'Panaderoso',
  'whatsapp': '8129332077',
  'contactName': 'Alfonso Núñez',
  'baseLat': baseLat,
  'baseLng': baseLng,
  'shipping': {
    'enabled': true,
    'pricePerKm': 4,
    'tiers': [
      {'minPieces': 1, 'customerShare': 1.0},
      {'minPieces': 2, 'customerShare': 0.25},
      {'minPieces': 6, 'customerShare': 0.0},
    ],
    'roundTo': 5,
    'roadFactor': 1.3,
  },
  'promos': {
    'loyaltyEnabled': true,
    'loyaltyGoal': 10,
    'welcomeEnabled': true,
    'welcomeMinPieces': 2,
    'giftProductId': '',
  },
  'forzarActualizar': true,
});

Map<String, dynamic> _item(String id, int qty, {Map<String, int>? flavors, String? gift}) {
  final p = demoProducts.firstWhere((p) => p.id == id);
  return {
    'productId': id,
    'name': p.name,
    'price': gift != null ? 0 : p.price,
    'qty': qty,
    'sabores': ?flavors,
    'regalo': ?gift,
  };
}

BakeryOrder _order(String id, Map<String, dynamic> m) => BakeryOrder.fromMap(id, {
  'customerId': 'lupita',
  'customerName': 'Lupita Garza',
  'phone': '81 1234 5678',
  'address': 'Calle Encino 214, Las Lomas, Monterrey',
  'addressNotes': 'Portón café, tocar el timbre',
  'lat': homeLat,
  'lng': homeLng,
  'paymentMethod': 'transferencia',
  ...m,
});

/// Pedidos de antes (para la tarjeta de lealtad): 8 piezas que suman.
List<BakeryOrder> pastOrders() => [
  _order('p1', {
    'items': [_item('choco', 2), _item('jyq', 1), _item('choco', 1, gift: 'bienvenida')],
    'deliveryDate': dayFromToday(-12),
    'slot': '09:00',
    'status': 'entregado',
    'shippingFee': 5,
    'paymentVerified': true,
    'lealtadPiezas': 3,
    'createdAt': demoNow().subtract(const Duration(days: 13)),
  }),
  _order('p2', {
    'items': [
      _item('choco', 3),
      _item('pizza', 2),
      _item('donas', 2, flavors: {'Chocolate': 2}),
    ],
    'deliveryDate': dayFromToday(-5),
    'slot': '10:00',
    'status': 'entregado',
    'shippingFee': 0,
    'paymentMethod': 'efectivo',
    'cashCollected': true,
    'lealtadPiezas': 7,
    'createdAt': demoNow().subtract(const Duration(days: 6)),
  }),
];

final orders = Live<List<BakeryOrder>>(_initialOrders());

List<BakeryOrder> _initialOrders() {
  final s = DemoData.scene;
  final list = <BakeryOrder>[...pastOrders()];
  if (s == 'pedidos' || s == 'mapa') {
    list.add(
      _order('n1', {
        'items': [
          _item('choco', 2),
          _item('jyq', 1),
          _item('donas', 3, flavors: {'Glaseado': 1, 'Chocolate': 1, 'Caramelo': 1}),
          _item('choco', 1, gift: 'lealtad'),
        ],
        'deliveryDate': s == 'mapa' ? dayFromToday(0) : dayFromToday(1),
        'slot': s == 'mapa' ? '11:00' : '09:00',
        'status': s == 'mapa' ? 'enCamino' : 'confirmado',
        'shippingFee': 5,
        'paymentMethod': 'transferencia',
        'paymentProofPath': 'captura.jpg',
        'paymentVerified': s == 'mapa',
        'lealtadPiezas': 6,
        'createdAt': demoNow().subtract(const Duration(hours: 20)),
      }),
    );
  }
  return list;
}

final chatMsgs = Live<List<ChatMessage>>([
  ChatMessage.fromMap('m1', {
    'from': 'cliente',
    'text': 'Hola! ¿Mañana me lo pueden llevar al trabajo en vez de a mi casa?',
    'at': demoNow().subtract(const Duration(minutes: 42)),
  }),
  ChatMessage.fromMap('m2', {
    'from': 'dueno',
    'text': '¡Claro que sí! En "Mis pedidos" toca "Cambiar" junto a la dirección y elige "Trabajo" 🐻',
    'at': demoNow().subtract(const Duration(minutes: 38)),
  }),
  ChatMessage.fromMap('m3', {
    'from': 'cliente',
    'text': 'Listo, ya quedó. ¡Gracias! 🥐',
    'at': demoNow().subtract(const Duration(minutes: 36)),
  }),
]);

class FakeRepo implements Repo {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    // ignore: avoid_print
    print('FakeRepo: falta ${invocation.memberName}');
    return const Stream<Never>.empty();
  }

  @override
  Stream<AppUser?> userStream(String uid) => demoUser.stream;

  @override
  Future<void> saveProfile(AppUser u) async => demoUser.value = u;

  @override
  Future<void> saveNameAndPhone(String uid, String name, String phone) async {}

  @override
  Future<void> saveAddresses(String uid, List<SavedAddress> list) async {}

  @override
  Stream<CustomerCredit> credit(String uid) => Stream.value(CustomerCredit(uid: uid));

  @override
  Stream<List<Product>> products({bool onlyAvailable = false}) => Stream.value(demoProducts);

  @override
  Stream<List<DeliveryDay>> deliveryDays({required String fromDate}) => Stream.value(demoDays());

  @override
  Stream<Map<String, DayStock>> dayStocks({required String fromDate}) => Stream.value({
    dayFromToday(1): DayStock(date: dayFromToday(1), used: const {'Masa de croissant': 12}),
  });

  @override
  Stream<List<PickupPoint>> pickupPoints() => Stream.value(const []);

  @override
  Stream<AppConfig> config() => Stream.value(demoConfig());

  @override
  Future<String> uploadPaymentProof(String uid, Uint8List bytes) async => 'captura.jpg';

  @override
  Future<void> attachPaymentProof(String orderId, String path) async {}

  @override
  Stream<List<BakeryOrder>> myOrders(String uid) =>
      orders.stream.map((l) => l.where((o) => o.isPending).toList());

  @override
  Stream<BakeryOrder?> order(String id) => orders.stream.map((l) => l.where((o) => o.id == id).firstOrNull);

  @override
  Stream<List<BakeryOrder>> myOrdersAll(String uid) => orders.stream;

  @override
  Stream<List<Review>> myReviews(String uid) => Stream.value(const []);

  @override
  Stream<List<Review>> featuredReviews() => Stream.value(const []);

  @override
  Future<void> sendSuggestion({required String uid, required String name, required String text}) async {}

  @override
  Stream<List<Suggestion>> mySuggestions(String uid) => Stream.value(const []);

  @override
  Future<bool> sendDayRequest(DayRequest r) async => true;

  @override
  Stream<List<DayRequest>> myDayRequests(String uid) => Stream.value(const []);

  @override
  Future<void> deleteDayRequest(String id) async {}

  @override
  Stream<ChatThread?> chat(String customerId) => Stream.value(
    ChatThread.fromMap(customerId, {
      'customerName': 'Lupita Garza',
      'lastText': 'Listo',
      'lastFrom': 'cliente',
      'unreadCustomer': 0,
    }),
  );

  @override
  Stream<List<ChatMessage>> chatMessages(String customerId, {int limit = 300}) => chatMsgs.stream;

  @override
  Future<void> markChatRead(String customerId, {required bool asOwner}) async {}

  @override
  Stream<TrackingInfo> tracking() => Stream.value(
    TrackingInfo.fromMap({
      'active': true,
      'lat': 25.7010,
      'lng': -100.3240,
      'updatedAt': demoNow().subtract(const Duration(seconds: 20)),
      'date': dayFromToday(0),
      'viewers': ['lupita'],
      'ahead': {'lupita': 1},
      'eta': {'lupita': 12},
      'etaAt': demoNow().subtract(const Duration(seconds: 20)),
    }),
  );

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<int> changeOrderAddress(String orderId, SavedAddress a) async => 0;

  @override
  Future<void> skipReview(String uid, String orderId) async {}

  @override
  Future<void> saveReview(Review r, {required bool isNew}) async {}
}
