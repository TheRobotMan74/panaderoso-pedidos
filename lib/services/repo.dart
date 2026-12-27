import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../logic/account.dart' show VerifySend;
import '../logic/costs.dart';
import '../logic/credit.dart';
import '../logic/day_requests.dart' show DayAnswer;
import '../logic/geo.dart' show approxCoord;
import '../logic/insumos.dart';
import '../logic/money.dart';
import '../logic/market.dart' show marketExtrasFrom, marketPricesFrom;
import '../logic/pickup_points.dart' show upsertPickupPoint;
import '../models.dart';
import 'updates.dart';

/// Acceso a los datos en Firebase. Colecciones:
/// users, products, deliveryDays, dayStock, orders, config/app, tracking/current,
/// reviews (una por pedido), suggestions (ideas de pan nuevo), dayRequests
/// (días y horas que sugieren los clientes), markets y marketSales (mercadito;
/// lo que solo se vende ahí, como el café, y los precios fijos, en config/mercadito),
/// chats (chat directo de cada cliente con el dueño, con sus mensajes adentro),
/// saldos (saldo a favor de cada cliente; solo lo escribe el servidor),
/// config/costos (lo que cuesta hacer cada pan y su receta, para la ganancia real; solo el dueño),
/// config/salida (el punto de salida exacto; solo el dueño),
/// insumos, compras y mermas (inventario de lo que se usa para hornear; solo el dueño),
/// movimientos (gastos e ingresos anotados a mano, también personales; solo el dueño).
class Repo {
  Repo._();

  /// Solo las fotos de la App Store lo cambian, por uno con datos de ejemplo (tool/capturas).
  static Repo instance = Repo._();

  final _db = FirebaseFirestore.instance;
  final _storage = FirebaseStorage.instance;

  // ---------- Usuarios ----------

  Stream<AppUser?> userStream(String uid) => _db
      .collection('users')
      .doc(uid)
      .snapshots()
      .map((s) => s.exists ? AppUser.fromMap(uid, s.data()!) : null);

  Future<void> saveProfile(AppUser u) => _db
      .collection('users')
      .doc(u.uid)
      .set(u.toProfileMap(), SetOptions(merge: true));

  /// Solo nombre y teléfono (las direcciones se guardan aparte).
  Future<void> saveNameAndPhone(String uid, String name, String phone) =>
      _db.collection('users').doc(uid).set({'name': name, 'phone': phone}, SetOptions(merge: true));

  /// Guarda sus direcciones (de 1 a 3). La primera es la principal: también se copia a
  /// address/lat/lng, que es lo que leen las versiones viejas de la app y el servidor.
  Future<void> saveAddresses(String uid, List<SavedAddress> list) {
    if (list.isEmpty) throw ArgumentError('Debe quedar por lo menos una dirección');
    final main = list.first;
    return _db.collection('users').doc(uid).set({
      'addresses': list.take(maxAddresses).map((a) => a.toMap()).toList(),
      'address': main.address,
      'addressNotes': main.notes,
      'lat': main.lat,
      'lng': main.lng,
    }, SetOptions(merge: true));
  }

  /// Cambia a dónde se entrega un pedido que todavía no sale. El servidor revisa
  /// que se pueda y vuelve a calcular el envío. Regresa el envío nuevo.
  Future<int> changeOrderAddress(String orderId, SavedAddress a) async {
    try {
      final r = await FirebaseFunctions.instance.httpsCallable('cambiarDireccion').call<Object?>({
        'orderId': orderId,
        'address': a.address,
        'addressNotes': a.notes,
        'lat': a.lat,
        'lng': a.lng,
      });
      return ((r.data as Map?)?['shippingFee'] as num?)?.toInt() ?? 0;
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'not-found') {
        // La función todavía no está publicada en el servidor.
        throw RejectedByServer('Esta opción todavía no está lista. Escríbenos por WhatsApp para cambiarla.');
      }
      throw RejectedByServer(e.message ?? 'No se pudo cambiar la dirección.');
    }
  }

  /// Quita el aviso de este celular de la cuenta (al cerrar sesión), para que no
  /// le sigan llegando a este celular los avisos de la cuenta anterior.
  Future<void> removeFcmToken(String uid, String token) =>
      _db.collection('users').doc(uid).update({
        'fcmTokens': FieldValue.arrayRemove([token]),
      });

  /// Estado de los avisos de este celular en la cuenta, en una sola escritura:
  /// [ok] = notificaciones prendidas y token guardado (el dueño ve 🔕 si es false);
  /// [token] = a dónde mandarle los avisos (se suma a los de sus otros celulares).
  Future<void> savePush(String uid, {required bool ok, String? token}) =>
      _db.collection('users').doc(uid).set({
        'pushOk': ok,
        'pushCheckedAt': FieldValue.serverTimestamp(),
        if (token != null) 'fcmTokens': FieldValue.arrayUnion([token]),
      }, SetOptions(merge: true));

  /// Clientes que tienen apagadas las notificaciones. Solo el dueño.
  Stream<Set<String>> customersWithoutPush() => _db
      .collection('users')
      .where('pushOk', isEqualTo: false)
      .snapshots()
      .map((s) => s.docs.map((d) => d.id).toSet());

  /// Todas las cuentas de clientes (para la sección Clientes). Solo el dueño.
  /// Sin la del dueño ni las de la tablet del mercadito.
  Stream<List<AppUser>> customers() => _db.collection('users').snapshots().map((s) => [
        for (final d in s.docs)
          if (!const ['dueno', 'caja'].contains(d.data()['role'])) AppUser.fromMap(d.id, d.data()),
      ]);

  // ---------- Saldo a favor ----------

  /// El saldo a favor de un cliente (0 si nunca ha tenido).
  Stream<CustomerCredit> credit(String uid) =>
      _db.collection('saldos').doc(uid).snapshots().map((s) => CustomerCredit.fromMap(uid, s.data()));

  /// El saldo de todos los clientes que han tenido alguno. Solo el dueño.
  Stream<Map<String, CustomerCredit>> allCredits() => _db.collection('saldos').snapshots().map((s) => {
        for (final d in s.docs) d.id: CustomerCredit.fromMap(d.id, d.data()),
      });

  /// El dueño pone (positivo) o quita (negativo) saldo a favor. Lo hace el servidor
  /// (función ajustarSaldo), que anota quién, cuándo y por qué, y le avisa al
  /// cliente si se le puso. Regresa cómo quedó el saldo.
  Future<double> adjustCredit(String uid, double change, String note) async {
    try {
      final r = await FirebaseFunctions.instance.httpsCallable('ajustarSaldo').call<Object?>({
        'uid': uid,
        'cambio': change,
        'nota': note,
      });
      return ((r.data as Map?)?['saldo'] as num?)?.toDouble() ?? 0;
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'not-found') {
        throw const RejectedByServer('Falta publicar las funciones nuevas en el servidor (firebase deploy).');
      }
      throw RejectedByServer(e.message ?? 'No se pudo cambiar el saldo.');
    }
  }

  /// Manda el correo para cambiar la contraseña. Primero intenta el correo bonito
  /// de Panaderoso (sale del Gmail de la panadería, función "mandarRecuperacion").
  /// Si el servidor no puede, manda el correo normal de Firebase, que también llega en español.
  /// Lanza [FirebaseAuthException] si el correo no es válido o no hay internet.
  Future<void> sendPasswordReset(String email) async {
    try {
      await FirebaseFunctions.instance
          .httpsCallable('mandarRecuperacion', options: HttpsCallableOptions(timeout: const Duration(seconds: 20)))
          .call<void>({'email': email});
      return;
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'invalid-argument') throw FirebaseAuthException(code: 'invalid-email');
    } catch (_) {
      // Cualquier otra falla se resuelve abajo con el correo de Firebase.
    }
    await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
  }

  // ---------- Protección contra trolls (ver lib/logic/account.dart) ----------

  /// Manda el correo para que el cliente confirme su correo. Primero el bonito de
  /// Panaderoso (función "mandarVerificacion", sale del Gmail de la panadería); si el
  /// servidor no puede, el normal de Firebase (en español).
  Future<VerifySend> sendVerificationEmail() async {
    try {
      final r = await FirebaseFunctions.instance
          .httpsCallable('mandarVerificacion', options: HttpsCallableOptions(timeout: const Duration(seconds: 20)))
          .call<Object?>();
      final m = r.data is Map ? r.data as Map : const {};
      if (m['verificado'] == true) return VerifySend.alreadyVerified;
      if (m['espera'] == true) return VerifySend.wait;
      return VerifySend.sent;
    } catch (_) {
      // Cualquier falla se resuelve abajo con el correo de Firebase.
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw StateError('Sin sesión');
    try {
      await user.sendEmailVerification();
    } on FirebaseAuthException catch (e) {
      if (e.code == 'too-many-requests') return VerifySend.wait;
      rethrow;
    }
    return VerifySend.sent;
  }

  /// ¿Ya tocó el enlace del correo? Le vuelve a preguntar a Firebase. Si ya, renueva
  /// la sesión (para que el servidor lo deje pedir y escribir luego luego) y quita la
  /// marca de "falta confirmar" (función "revisarCorreo").
  Future<bool> reloadEmailVerified() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return false;
    await user.reload();
    final fresh = FirebaseAuth.instance.currentUser;
    if (fresh == null || !fresh.emailVerified) return false;
    await fresh.getIdToken(true);
    unawaited(FirebaseFunctions.instance
        .httpsCallable('revisarCorreo')
        .call<Object?>()
        .then((_) {}, onError: (Object _) {}));
    return true;
  }

  /// El dueño bloquea (o desbloquea) a un cliente. Lo hace el servidor (función
  /// "bloquearCliente"): ya no puede pedir, escribir ni ver al repartidor.
  Future<void> setCustomerBlocked(String uid, bool blocked) =>
      _ownerCall('bloquearCliente', {'uid': uid, 'bloquear': blocked});

  /// El dueño confirma a mano el correo de un cliente (si no le llega el correo).
  Future<void> confirmCustomerEmail(String uid) => _ownerCall('confirmarCorreoCliente', {'uid': uid});

  Future<void> _ownerCall(String name, Map<String, Object?> data) async {
    try {
      await FirebaseFunctions.instance.httpsCallable(name).call<Object?>(data);
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'not-found') {
        // La función todavía no está publicada en el servidor.
        throw const RejectedByServer('Falta publicar esta opción en el servidor (firebase deploy).');
      }
      throw RejectedByServer(e.message ?? 'No se pudo. Intenta otra vez.');
    }
  }

  // ---------- Productos ----------

  Stream<List<Product>> products({bool onlyAvailable = false}) =>
      _db.collection('products').orderBy('sortOrder').snapshots().map((s) {
        final list = s.docs.map((d) => Product.fromMap(d.id, d.data())).toList();
        return onlyAvailable ? list.where((p) => p.available).toList() : list;
      });

  /// Cambia solo el grupo de masa de un producto ('' = cupo propio).
  Future<void> setProductGroup(String productId, String group) =>
      _db.collection('products').doc(productId).update({'stockGroup': group.trim()});

  Future<void> saveProduct(Product p) {
    final col = _db.collection('products');
    return p.id.isEmpty ? col.add(p.toMap()) : col.doc(p.id).set(p.toMap());
  }

  /// Con bytes (no archivo) para que funcione igual en el celular y en la compu.
  Future<String> uploadProductImage(Uint8List bytes) async {
    final ref = _storage.ref('products/${DateTime.now().millisecondsSinceEpoch}.jpg');
    await ref.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return ref.getDownloadURL();
  }

  // ---------- Días de entrega ----------

  Stream<List<DeliveryDay>> deliveryDays({required String fromDate}) => _db
      .collection('deliveryDays')
      .where(FieldPath.documentId, isGreaterThanOrEqualTo: fromDate)
      .snapshots()
      .map((s) => s.docs.map((d) => DeliveryDay.fromMap(d.id, d.data())).toList()
        ..sort((a, b) => a.date.compareTo(b.date)));

  /// Guarda el día. Si ya existía, se respeta si ya estaba en reparto.
  Future<void> saveDeliveryDay(DeliveryDay d) {
    final m = d.toMap()..remove('closed');
    return _db.collection('deliveryDays').doc(d.date).set(m, SetOptions(merge: true));
  }

  Future<void> setDayOpen(String date, bool open) =>
      _db.collection('deliveryDays').doc(date).update({'open': open});

  /// Cupo del día por grupo de masa. Un grupo sin número no tiene límite.
  Future<void> setDayStock(String date, Map<String, int> stock) =>
      _db.collection('deliveryDays').doc(date).update({'stock': stock});

  /// Panes ya apartados por día (lo lleva el servidor), en vivo.
  Stream<Map<String, DayStock>> dayStocks({required String fromDate}) => _db
      .collection('dayStock')
      .where(FieldPath.documentId, isGreaterThanOrEqualTo: fromDate)
      .snapshots()
      .map((s) => {for (final d in s.docs) d.id: DayStock.fromMap(d.id, d.data())});

  /// Al empezar a repartir: ya no se aceptan pedidos para ese día.
  Future<void> closeDeliveryDay(String date) =>
      _db.collection('deliveryDays').doc(date).update({'closed': true});

  /// Mueve un día a otra fecha y/o le cambia el horario. Sus pedidos y su cupo
  /// se pasan solos y a cada cliente le llega un aviso. Regresa cuántos se avisaron.
  Future<int> moveDeliveryDay({
    required String from,
    required String to,
    required List<String> slots,
    int slotMinutes = 60,
  }) async {
    try {
      final r = await FirebaseFunctions.instance.httpsCallable('moverDia').call<Map<Object?, Object?>>({
        'from': from,
        'to': to,
        'slots': slots,
        'slotMinutes': slotMinutes,
      });
      return (r.data['moved'] as num?)?.toInt() ?? 0;
    } on FirebaseFunctionsException catch (e) {
      throw RejectedByServer(e.message ?? 'No se pudo mover el día.');
    }
  }

  /// Manda un mensaje escrito por el dueño como notificación: a todos los clientes
  /// con pedido pendiente en [date], o solo a [customerIds]. Lo valida el servidor
  /// (solo el dueño). Regresa (a cuántos les llegó, cuántos no tienen avisos).
  Future<(int, int)> sendOwnerMessage(String text, {String? date, List<String>? customerIds}) async {
    try {
      final r = await FirebaseFunctions.instance.httpsCallable('mandarMensaje').call<Map<Object?, Object?>>({
        'mensaje': text,
        'dia': ?date,
        'clientes': ?customerIds,
      });
      return (
        (r.data['enviados'] as num?)?.toInt() ?? 0,
        (r.data['sinAvisos'] as num?)?.toInt() ?? 0,
      );
    } on FirebaseFunctionsException catch (e) {
      throw RejectedByServer(e.message ?? 'No se pudo mandar el mensaje.');
    }
  }

  /// Guarda el orden de entrega acomodado a mano. Una lista vacía lo borra
  /// y la app vuelve a armar la ruta sola.
  Future<void> saveRouteOrder(String date, List<String> orderIds) =>
      _db.collection('deliveryDays').doc(date).set(
        {'routeOrder': orderIds.isEmpty ? FieldValue.delete() : orderIds},
        SetOptions(merge: true),
      );

  /// Día especial: avisa a los clientes del día que ya llegaste al punto de entrega
  /// (la función avisoLlegadaPunto manda la notificación una sola vez).
  Future<void> markArrivedAtPickup(String date) =>
      _db.collection('deliveryDays').doc(date).set({'llegue': true}, SetOptions(merge: true));

  /// Lugares de entrega frecuentes (FIME, …) para no marcarlos cada vez.
  /// Van en su propio documento para que guardar Ajustes no los borre.
  Stream<List<PickupPoint>> pickupPoints() => _db
      .collection('config')
      .doc('puntos')
      .snapshots()
      .map((s) => [
            for (final p in (s.data()?['lista'] as List? ?? const []))
              ?PickupPoint.fromMap(p),
          ]);

  /// Guarda (o actualiza, por nombre) un lugar frecuente. Al abrir un día especial
  /// no se le quita el switch "lo pueden elegir los clientes" si ya lo tenía.
  Future<void> savePickupPoint(PickupPoint p) => _editPickupPoints(
      (list) => upsertPickupPoint(list, p, keepCustomerSwitch: true));

  /// Cambia un lugar guardado desde Ajustes (nombre, mapa, indicaciones o el switch).
  Future<void> updatePickupPoint(PickupPoint old, PickupPoint next) =>
      _editPickupPoints((list) => upsertPickupPoint(list, next, replacing: old));

  Future<void> removePickupPoint(PickupPoint p) =>
      _editPickupPoints((list) => [for (final q in list) if (!q.sameAs(p)) q]);

  Future<void> _editPickupPoints(List<PickupPoint> Function(List<PickupPoint>) edit) async {
    final ref = _db.collection('config').doc('puntos');
    await _db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      final list = [
        for (final x in (snap.data()?['lista'] as List? ?? const []))
          ?PickupPoint.fromMap(x),
      ];
      tx.set(ref, {'lista': [for (final q in edit(list)) q.toSavedMap()]});
    });
  }

  /// Cambia el lugar de entrega de un día que todavía no tiene pedidos
  /// (null = vuelve a ser a domicilio).
  Future<void> setDayPickup(String date, PickupPoint? p) =>
      _db.collection('deliveryDays').doc(date).update({'punto': p?.toMap()});

  Future<void> deleteDeliveryDay(String date) =>
      _db.collection('deliveryDays').doc(date).delete();

  // ---------- Configuración ----------

  Stream<AppConfig> config() => _db
      .collection('config')
      .doc('app')
      .snapshots()
      .map((s) => AppConfig.fromMap(s.data()));

  /// Punto de salida exacto ({lat, lng}). Solo lo lee el dueño (firestore.rules); en
  /// config/app, que leen todos, va uno aproximado para calcular el envío.
  DocumentReference<Map<String, dynamic>> get _start => _db.collection('config').doc('salida');

  /// La configuración con el punto de salida exacto (ruta, gasolina, Ajustes).
  /// Solo para las pantallas del dueño: a un cliente no lo dejan leerla.
  Stream<AppConfig> ownerConfig() {
    final app = _db.collection('config').doc('app');
    late final StreamController<AppConfig> out;
    StreamSubscription<Object?>? subApp, subStart;
    DocumentSnapshot<Map<String, dynamic>>? a, s;
    var startReady = false;
    void emit() {
      final doc = a;
      if (doc == null || !startReady || out.isClosed) return;
      out.add(AppConfig.fromMap(doc.data(), start: s?.data()));
    }

    // broadcast, como los snapshots de Firestore: una pantalla lo puede volver a escuchar.
    out = StreamController<AppConfig>.broadcast(
      onListen: () {
        a = null;
        s = null;
        startReady = false;
        _splitStart().catchError((Object e) => debugPrint('Punto de salida: $e'));
        subApp = app.snapshots().listen((d) {
          a = d;
          emit();
        }, onError: out.addError);
        subStart = _start.snapshots().listen((d) {
          s = d;
          startReady = true;
          emit();
        }, onError: (Object _) {
          // Sin el exacto se sigue con el aproximado.
          startReady = true;
          emit();
        });
      },
      onCancel: () async {
        await subApp?.cancel();
        await subStart?.cancel();
      },
    );
    return out.stream;
  }

  static bool _startSplit = false;

  /// Antes el punto de salida exacto se guardaba en config/app (y una versión vieja
  /// del panel lo puede volver a poner ahí). Al abrir el dueño la app con internet,
  /// se pasa a config/salida y en config/app queda el aproximado.
  Future<void> _splitStart() async {
    if (_startSplit) return;
    _startSplit = true;
    final app = _db.collection('config').doc('app');
    try {
      await _db.runTransaction((tx) async {
        final data = (await tx.get(app)).data();
        final lat = (data?['baseLat'] as num?)?.toDouble();
        final lng = (data?['baseLng'] as num?)?.toDouble();
        if (lat == null || lng == null) return;
        if (lat == approxCoord(lat) && lng == approxCoord(lng)) return; // Ya está aproximado.
        tx.set(_start, {'lat': lat, 'lng': lng});
        tx.update(app, {'baseLat': approxCoord(lat), 'baseLng': approxCoord(lng)});
      });
    } catch (_) {
      _startSplit = false; // Sin internet: se intenta la próxima vez.
      rethrow;
    }
  }

  /// Guarda el punto de salida del reparto sin tocar lo demás.
  Future<void> saveBaseLocation(double lat, double lng) {
    final batch = _db.batch()
      ..set(_start, {'lat': lat, 'lng': lng})
      ..set(_db.collection('config').doc('app'), {'baseLat': approxCoord(lat), 'baseLng': approxCoord(lng)},
          SetOptions(merge: true));
    return batch.commit();
  }

  /// Guarda Ajustes. El punto exacto casi siempre ya está en config/salida (se guarda
  /// al marcarlo); aquí solo se vuelve a poner si [c] lo trae, nunca el aproximado.
  Future<void> saveConfig(AppConfig c) {
    final batch = _db.batch()..set(_db.collection('config').doc('app'), c.toMap());
    final lat = c.baseLat, lng = c.baseLng;
    if (lat != null && lng != null && (lat != approxCoord(lat) || lng != approxCoord(lng))) {
      batch.set(_start, {'lat': lat, 'lng': lng});
    }
    return batch.commit();
  }

  /// Prende o apaga "Pedir solo con la app al día" sin tocar lo demás.
  Future<void> saveForceUpdate(bool on) =>
      _db.collection('config').doc('app').set({'forzarActualizar': on}, SetOptions(merge: true));

  // ---------- Costos (ganancia real) ----------

  /// Lo que cuesta hacer cada pan, para la ganancia real en Ventas. Solo lo lee
  /// el dueño (firestore.rules). Ver logic/costs.dart.
  DocumentReference<Map<String, dynamic>> get _costs => _db.collection('config').doc('costos');

  Stream<CostBook> costs() => _costs.snapshots().map((s) => CostBook.fromMap(s.data()));

  /// Guarda el costo de un pan (reemplaza solo ese pan). Sin await: funciona sin señal.
  Future<void> saveItemCost(ItemCost c) => _costs.set({
        'items': {c.id: c.toMap()},
      }, SetOptions(mergeFields: [FieldPath(['items', c.id])]));

  Future<void> removeItemCost(String id) => _costs.set({
        'items': {id: FieldValue.delete()},
      }, SetOptions(merge: true));

  /// Restar o no la gasolina, y su precio por km (null = el del envío).
  Future<void> saveGasCost({required bool on, double? perKm}) => _costs.set({
        'gasolina': on,
        'gasolinaPorKm': perKm ?? FieldValue.delete(),
      }, SetOptions(merge: true));

  // ---------- Insumos (inventario, compras y precios) ----------
  // Solo los lee y escribe el dueño (firestore.rules). Ver logic/insumos.dart.
  // Sin await al llamarlos: así se puede anotar una compra en la tienda sin señal.

  CollectionReference<Map<String, dynamic>> get _supplies => _db.collection('insumos');
  CollectionReference<Map<String, dynamic>> get _purchases => _db.collection('compras');
  CollectionReference<Map<String, dynamic>> get _waste => _db.collection('mermas');

  Stream<List<Supply>> supplies() =>
      _supplies.snapshots().map((s) => [for (final d in s.docs) Supply.fromMap(d.id, d.data())]);

  Stream<List<Purchase>> purchases() =>
      _purchases.snapshots().map((s) => [for (final d in s.docs) Purchase.fromMap(d.id, d.data())]);

  Stream<List<Waste>> waste() =>
      _waste.snapshots().map((s) => [for (final d in s.docs) Waste.fromMap(d.id, d.data())]);

  /// Guarda un insumo sin tocar su conteo (ese va en [saveCounts]).
  Future<void> saveSupply(Supply s) =>
      _supplies.doc(s.id).set(s.toMap()..remove('conteo'), SetOptions(merge: true));

  Future<void> deleteSupply(String id) => _supplies.doc(id).delete();

  /// Guarda lo contado: id del insumo → conteo.
  Future<void> saveCounts(Map<String, StockCount> counts) {
    final batch = _db.batch();
    counts.forEach((id, c) => batch.set(_supplies.doc(id), {'conteo': c.toMap()}, SetOptions(merge: true)));
    return batch.commit();
  }

  String newPurchaseId() => _purchases.doc().id;

  /// Guarda una compra. Con [before], también pone lo que quedaba antes (la
  /// primera vez, cuando el insumo nunca se ha contado).
  Future<void> savePurchase(Purchase p, {StockCount? before}) {
    final batch = _db.batch()..set(_purchases.doc(p.id), p.toMap());
    if (before != null) {
      batch.set(_supplies.doc(p.supplyId), {'conteo': before.toMap()}, SetOptions(merge: true));
    }
    return batch.commit();
  }

  Future<void> deletePurchase(String id) => _purchases.doc(id).delete();

  /// Anota pan que se horneó y no se vendió.
  Future<void> addWaste(Waste w) => _waste.doc().set(w.toMap());

  Future<void> deleteWaste(String id) => _waste.doc(id).delete();

  // ---------- Dinero (gastos e ingresos anotados a mano) ----------
  // Solo los lee y escribe el dueño (firestore.rules). Ver logic/money.dart.

  CollectionReference<Map<String, dynamic>> get _movements => _db.collection('movimientos');

  Stream<List<Movement>> movements() =>
      _movements.snapshots().map((s) => [for (final d in s.docs) Movement.fromMap(d.id, d.data())]);

  String newMovementId() => _movements.doc().id;

  Future<void> saveMovement(Movement m) => _movements.doc(m.id).set(m.toMap());

  Future<void> deleteMovement(String id) => _movements.doc(id).delete();

  /// Guarda un ticket completo: sus insumos (suben el inventario) y lo demás como
  /// un movimiento. Todo junto o nada, para que no quede a medias. [replaces] es un
  /// movimiento que ya existía y que quedó todo en insumos (se quita, para no contarlo doble).
  Future<void> saveTicket({Movement? movement, List<TicketLine> lines = const [], String? replaces}) {
    final batch = _db.batch();
    if (movement != null) batch.set(_movements.doc(movement.id), movement.toMap());
    if (replaces != null && replaces != movement?.id) batch.delete(_movements.doc(replaces));
    for (final l in lines) {
      batch.set(_purchases.doc(l.purchase.id), l.purchase.toMap());
      if (l.before case final before?) {
        batch.set(_supplies.doc(l.supply.id), {'conteo': before.toMap()}, SetOptions(merge: true));
      }
    }
    return batch.commit();
  }

  /// Deshace un ticket recién guardado. El conteo de lo que había se queda.
  Future<void> deleteTicket({Movement? movement, List<TicketLine> lines = const []}) {
    final batch = _db.batch();
    if (movement != null) batch.delete(_movements.doc(movement.id));
    for (final l in lines) {
      batch.delete(_purchases.doc(l.purchase.id));
    }
    return batch.commit();
  }

  /// Mete de un jalón lo que viene de la hoja: insumos nuevos, compras y recetas.
  Future<void> importSupplies({
    required List<Supply> supplies,
    required List<Purchase> purchases,
    required List<ItemCost> recipes,
  }) async {
    final writes = <void Function(WriteBatch)>[
      for (final s in supplies) (b) => b.set(_supplies.doc(s.id), s.toMap(), SetOptions(merge: true)),
      for (final p in purchases) (b) => b.set(_purchases.doc(p.id), p.toMap()),
      for (final r in recipes)
        (b) => b.set(_costs, {
              'items': {r.id: r.toMap()},
            }, SetOptions(mergeFields: [FieldPath(['items', r.id])])),
    ];
    for (var i = 0; i < writes.length; i += 400) {
      final batch = _db.batch();
      for (final w in writes.skip(i).take(400)) {
        w(batch);
      }
      await batch.commit();
    }
  }

  // ---------- Pedidos ----------

  /// Sube la captura de la transferencia y regresa su ruta en Storage.
  /// Sube la captura de la transferencia (ya leída) y regresa dónde quedó.
  Future<String> uploadPaymentProof(String uid, Uint8List bytes) async {
    final path = 'payment-proofs/$uid/${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _storage.ref(path).putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return path;
  }

  Future<String> paymentProofUrl(String path) => _storage.ref(path).getDownloadURL();

  /// El cliente pone la captura en un pedido que hizo sin ella (desde Mis pedidos).
  /// Las reglas solo lo dejan una vez y solo en transferencias que nadie ha marcado.
  Future<void> attachPaymentProof(String orderId, String path) =>
      _db.collection('orders').doc(orderId).update({'paymentProofPath': path});

  /// Hace el pedido en el servidor: ahí se revisa y se aparta el cupo en un solo
  /// paso, así dos personas pidiendo al mismo tiempo no pueden pasarse del cupo.
  /// Si ya no alcanza, lanza [RejectedByServer] con el motivo para el cliente.
  /// Regresa cuántos panes gratis le puso el servidor al pedido.
  /// [creditShown] es el saldo a favor que se le descontó en la pantalla (null si
  /// todavía no se sabía su saldo: entonces no se descuenta y se queda para después).
  Future<int> createOrder(BakeryOrder o, {double? creditShown, String? chosenPoint}) async {
    try {
      final r = await FirebaseFunctions.instance.httpsCallable('hacerPedido').call<Object?>({
        ...o.toNewOrderMap(),
        // Eligió "Entrega especial en Acuity" en un día a domicilio: el servidor
        // revisa que ese lugar se pueda elegir y pone su ubicación (sin envío).
        'puntoElegido': ?chosenPoint,
        // Qué versión de la app trae: con una vieja el servidor no deja pedir.
        'app': await Updates.appInfo(),
        // El envío que vio el cliente: si el servidor calcula otro, no se hace el
        // pedido y se lanza [ShippingChanged] para enseñarle el nuevo.
        'envioMostrado': o.shippingFee,
        // Igual con el saldo a favor: si cambió, no se hace el pedido.
        'saldoMostrado': ?creditShown,
      });
      final regalos = (r.data as Map?)?['regalos'];
      if (regalos is! Map) return 0;
      return regalos.values.whereType<num>().fold<int>(0, (s, n) => s + n.toInt());
    } on FirebaseFunctionsException catch (e) {
      final envio = e.details is Map ? (e.details as Map)['envio'] : null;
      if (e.code == 'aborted' && envio is num) throw ShippingChanged(envio.toInt());
      final actualizar = e.details is Map ? (e.details as Map)['actualizar'] : null;
      if (actualizar is String) {
        throw NeedsUpdate(e.message ?? 'Actualiza la app para poder pedir.', actualizar);
      }
      if (e.code == 'aborted') throw RejectedByServer(e.message ?? 'Algo cambió. Revisa tu total.');
      if (const ['resource-exhausted', 'failed-precondition', 'invalid-argument'].contains(e.code)) {
        throw RejectedByServer(e.message ?? 'Ya no hay cupo para ese día.');
      }
      rethrow;
    }
  }

  /// Borra la cuenta del cliente y sus datos (lo hace el servidor, función "borrarCuenta").
  /// Si tiene un pedido pendiente no se puede: lanza [RejectedByServer] con el motivo.
  Future<void> deleteMyAccount() async {
    try {
      await FirebaseFunctions.instance
          .httpsCallable('borrarCuenta', options: HttpsCallableOptions(timeout: const Duration(seconds: 60)))
          .call<Object?>();
    } on FirebaseFunctionsException catch (e) {
      if (const ['failed-precondition', 'unauthenticated'].contains(e.code)) {
        throw RejectedByServer(e.message ?? 'No se pudo borrar la cuenta.');
      }
      rethrow;
    }
  }

  /// Borra el pedido para siempre: desaparece también en el celular del cliente
  /// y su lugar en el cupo del día se libera.
  Future<void> deleteOrder(String id) => _db.collection('orders').doc(id).delete();

  /// Borra varios pedidos de un jalón (por ejemplo, los de prueba).
  Future<void> deleteOrders(List<String> ids) async {
    for (var i = 0; i < ids.length; i += 200) {
      final batch = _db.batch();
      for (final id in ids.skip(i).take(200)) {
        batch.delete(_db.collection('orders').doc(id));
      }
      await batch.commit();
    }
  }

  Stream<List<BakeryOrder>> myOrders(String uid) => _db
      .collection('orders')
      .where('customerId', isEqualTo: uid)
      .orderBy('createdAt', descending: true)
      .limit(50)
      .snapshots()
      .map(_toOrders);

  /// Un pedido, en vivo (para el mapa de "¿Dónde va mi pedido?").
  Stream<BakeryOrder?> order(String id) => _db
      .collection('orders')
      .doc(id)
      .snapshots()
      .map((d) => d.exists ? BakeryOrder.fromMap(d.id, d.data()!) : null);

  /// Todos los pedidos del cliente, para su tarjeta de lealtad.
  Stream<List<BakeryOrder>> myOrdersAll(String uid) => _db
      .collection('orders')
      .where('customerId', isEqualTo: uid)
      .snapshots()
      .map(_toOrders);

  /// Todos los pedidos (para ver la tarjeta de lealtad de cada cliente). Solo el dueño.
  Stream<List<BakeryOrder>> allOrders() =>
      _db.collection('orders').snapshots().map(_toOrders);

  /// Pedidos para entregar desde [fromDate] (para el panel del dueño).
  Stream<List<BakeryOrder>> ordersFrom(String fromDate) => _db
      .collection('orders')
      .where('deliveryDate', isGreaterThanOrEqualTo: fromDate)
      .orderBy('deliveryDate')
      .snapshots()
      .map(_toOrders);

  /// Pedidos para entregar entre [fromDate] y antes de [toDate] (para el Historial).
  Stream<List<BakeryOrder>> ordersBetween(String fromDate, String toDate) => _db
      .collection('orders')
      .where('deliveryDate', isGreaterThanOrEqualTo: fromDate)
      .where('deliveryDate', isLessThan: toDate)
      .orderBy('deliveryDate')
      .snapshots()
      .map(_toOrders);

  Future<void> updateOrder(String id, Map<String, dynamic> changes) =>
      _db.collection('orders').doc(id).update(changes);

  /// Guarda un pedido que anotó el dueño a mano (ver logic/manual_orders.dart):
  /// uno nuevo si [id] es null, o cambia ese. Va directo a Firestore (sin
  /// hacerPedido): sin señal se queda en el celular y se sube solo después, así
  /// que el Future puede tardar en terminar. Regresa el id del pedido.
  (String, Future<void>) saveManualOrder(Map<String, dynamic> data, {String? id}) {
    final orders = _db.collection('orders');
    if (id != null) return (id, orders.doc(id).update(data));
    final ref = orders.doc();
    return (
      ref.id,
      ref.set({
        ...data,
        'paymentProofPath': null,
        'nearNotified': false,
        'createdAt': FieldValue.serverTimestamp(),
      }),
    );
  }

  /// Cambia la fecha y el horario de un pedido (ver logic/move_order.dart).
  /// Va directo a Firestore: sin señal se queda en el celular y se sube solo
  /// después, así que el Future puede tardar. El cupo de los dos días lo recuenta
  /// el servidor solo.
  Future<void> moveOrder(String id, Map<String, dynamic> changes) =>
      _db.collection('orders').doc(id).update({...changes, 'movedAt': FieldValue.serverTimestamp()});

  /// Pedidos anotados a mano (para no volver a escribir el teléfono y la
  /// dirección de quien ya te pidió así).
  Stream<List<BakeryOrder>> manualOrders() =>
      _db.collection('orders').where('manual', isEqualTo: true).snapshots().map(_toOrders);

  List<BakeryOrder> _toOrders(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => BakeryOrder.fromMap(d.id, d.data())).toList();

  // ---------- Reseñas ----------

  CollectionReference<Map<String, dynamic>> get _reviews => _db.collection('reviews');

  List<Review> _toReviews(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => Review.fromMap(d.id, d.data())).toList()
        ..sort((a, b) => (b.createdAt ?? DateTime(2100)).compareTo(a.createdAt ?? DateTime(2100)));

  /// Las reseñas que ha hecho el cliente.
  Stream<List<Review>> myReviews(String uid) =>
      _reviews.where('customerId', isEqualTo: uid).snapshots().map(_toReviews);

  /// Todas las reseñas, la más nueva primero. Solo el dueño.
  Stream<List<Review>> allReviews() => _reviews.snapshots().map(_toReviews);

  /// Las que el dueño escogió para que las vean todos los clientes.
  Stream<List<Review>> featuredReviews() =>
      _reviews.where('featured', isEqualTo: true).snapshots().map(_toReviews);

  /// Guarda la reseña del cliente. Si ya había una de ese pedido, se cambia
  /// (y le vuelve a salir como nueva al dueño).
  Future<void> saveReview(Review r, {required bool isNew}) {
    final doc = _reviews.doc(r.orderId);
    if (isNew) {
      return doc.set({...r.toCustomerMap(), 'createdAt': FieldValue.serverTimestamp()});
    }
    return doc.update({
      'rating': r.rating,
      'comment': r.comment,
      'photoPath': r.photoPath,
      'seen': false,
      'featured': false,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<String> uploadReviewPhoto(String uid, Uint8List bytes) async {
    final path = 'review-photos/$uid/${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _storage.ref(path).putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
    return path;
  }

  final _photoUrls = <String, Future<String>>{};

  /// Enlace de la foto (se recuerda, para no pedirlo cada vez que se dibuja).
  Future<String> reviewPhotoUrl(String path) => _photoUrls.putIfAbsent(path, () {
        final f = _storage.ref(path).getDownloadURL();
        f.catchError((Object _) {
          _photoUrls.remove(path);
          return '';
        });
        return f;
      });

  /// El cliente no quiere calificar este pedido: ya no se le pregunta en el inicio.
  Future<void> skipReview(String uid, String orderId) =>
      _db.collection('users').doc(uid).set({'reviewSkipped': orderId}, SetOptions(merge: true));

  /// Solo el dueño: mostrarla o no a los clientes.
  Future<void> setReviewFeatured(String orderId, bool featured) =>
      _reviews.doc(orderId).update({'featured': featured});

  Future<void> deleteReview(String orderId) => _reviews.doc(orderId).delete();

  // ---------- Ideas de pan ----------

  CollectionReference<Map<String, dynamic>> get _suggestions => _db.collection('suggestions');

  List<Suggestion> _toSuggestions(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => Suggestion.fromMap(d.id, d.data())).toList()
        ..sort((a, b) => (b.createdAt ?? DateTime(2100)).compareTo(a.createdAt ?? DateTime(2100)));

  Future<void> sendSuggestion({required String uid, required String name, required String text}) =>
      _suggestions.add({
        'customerId': uid,
        'customerName': name,
        'text': text,
        'seen': false,
        'liked': false,
        'createdAt': FieldValue.serverTimestamp(),
      });

  Stream<List<Suggestion>> mySuggestions(String uid) =>
      _suggestions.where('customerId', isEqualTo: uid).snapshots().map(_toSuggestions);

  /// Todas las ideas, la más nueva primero. Solo el dueño.
  Stream<List<Suggestion>> allSuggestions() => _suggestions.snapshots().map(_toSuggestions);

  /// Solo el dueño: "Me gusta la idea" (el cliente lo ve en su app).
  Future<void> setSuggestionLiked(String id, bool liked) =>
      _suggestions.doc(id).update({'liked': liked});

  Future<void> deleteSuggestion(String id) => _suggestions.doc(id).delete();

  /// El dueño ya vio estas reseñas e ideas: se quita el numerito del panel.
  Future<void> markFeedbackSeen({List<String> reviews = const [], List<String> suggestions = const []}) async {
    final refs = [
      for (final id in reviews) _reviews.doc(id),
      for (final id in suggestions) _suggestions.doc(id),
    ];
    for (var i = 0; i < refs.length; i += 400) {
      final batch = _db.batch();
      for (final ref in refs.skip(i).take(400)) {
        batch.update(ref, {'seen': true});
      }
      await batch.commit();
    }
  }

  // ---------- Días que piden los clientes ----------

  CollectionReference<Map<String, dynamic>> get _dayRequests => _db.collection('dayRequests');

  List<DayRequest> _toDayRequests(QuerySnapshot<Map<String, dynamic>> s) =>
      s.docs.map((d) => DayRequest.fromMap(d.id, d.data())).toList()..sort((a, b) => a.date.compareTo(b.date));

  /// El cliente pide un día (con lo que deja listo para que su pedido se haga
  /// solo). Si ya había pedido ese día, se reemplaza (y vuelve a salir como nueva
  /// para el dueño). Regresa false si se guardó sin el pedido listo: pasa si
  /// todavía no se despliegan las reglas nuevas (entonces queda como sugerencia).
  Future<bool> sendDayRequest(DayRequest r) async {
    final doc = _dayRequests.doc(DayRequest.idFor(r.customerId, r.date));
    try {
      await doc.set({...r.toMap(), 'createdAt': FieldValue.serverTimestamp()});
      return true;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied' || r.order == null) rethrow;
      final map = r.toMap()..remove('pedido');
      await doc.set({...map, 'createdAt': FieldValue.serverTimestamp()});
      return false;
    }
  }

  /// Solo el dueño: contesta a los que pidieron [date]. Con [yes] (ya abriste ese
  /// día) a cada uno se le hace su pedido solo; si no, les llega el aviso de que
  /// ese día no habrá pan. Lanza [RejectedByServer] si el servidor no deja.
  Future<DayAnswer> answerDayRequests(String date, {required bool yes}) async {
    try {
      final r = await FirebaseFunctions.instance
          .httpsCallable('responderDiaPedido',
              options: HttpsCallableOptions(timeout: const Duration(seconds: 120)))
          .call<Object?>({'fecha': date, 'respuesta': yes ? 'si' : 'no'});
      return DayAnswer.fromMap((r.data as Map?) ?? const {});
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'not-found') {
        throw const RejectedByServer('Falta actualizar el servidor (firebase deploy --only functions).',
            code: 'sin-funcion');
      }
      if (const ['failed-precondition', 'invalid-argument', 'permission-denied'].contains(e.code)) {
        throw RejectedByServer(e.message ?? 'No se pudo.');
      }
      rethrow;
    }
  }

  Stream<List<DayRequest>> myDayRequests(String uid) =>
      _dayRequests.where('customerId', isEqualTo: uid).snapshots().map(_toDayRequests);

  /// Todas las sugerencias de días. Solo el dueño.
  Stream<List<DayRequest>> allDayRequests() => _dayRequests.snapshots().map(_toDayRequests);

  /// La borra el cliente (ya no la quiere) o el dueño.
  Future<void> deleteDayRequest(String id) => _dayRequests.doc(id).delete();

  /// Solo el dueño: ya las vio, o ya les avisó que abrió el día.
  Future<void> markDayRequests(Iterable<String> ids, {bool? seen, bool? notified}) async {
    final list = ids.toList();
    for (var i = 0; i < list.length; i += 400) {
      final batch = _db.batch();
      for (final id in list.skip(i).take(400)) {
        batch.update(_dayRequests.doc(id), {'seen': ?seen, 'notified': ?notified});
      }
      await batch.commit();
    }
  }

  /// Días que el dueño quitó del aviso de "Días que piden": fecha → la sugerencia
  /// más nueva que había al quitarlo (ver isDismissed). Va en su propio documento
  /// (no en dayRequests) para no tocar las reglas, y solo guarda fechas.
  DocumentReference<Map<String, dynamic>> get _dismissedDays => _db.collection('config').doc('diasQuePiden');

  Stream<Map<String, DateTime>> dismissedRequestDays() =>
      _dismissedDays.snapshots().map((s) => _requestDates(s.data()?['descartados']));

  /// Quita (fecha → hasta cuándo) o vuelve a mostrar (fecha → null) días del aviso.
  Future<void> setDismissedRequestDays(Map<String, DateTime?> changes) => _dismissedDays.set({
        'descartados': _requestDateChanges(changes),
      }, SetOptions(merge: true));

  /// Días que el dueño quitó a mano de la pantalla "Días que piden" (se van a
  /// "Ya atendidos"). Mismo documento y misma forma que los descartados.
  Stream<Map<String, DateTime>> hiddenRequestDays() =>
      _dismissedDays.snapshots().map((s) => _requestDates(s.data()?['archivados']));

  /// Quita de "Días que piden" (fecha → hasta cuándo) o la regresa (fecha → null).
  /// [dismissed] cambia de paso la tarjeta amarilla de "Días de entrega".
  /// Un mapa vacío no se manda: con merge, {} borraría lo que ya había.
  Future<void> setHiddenRequestDays(Map<String, DateTime?> hidden,
          {Map<String, DateTime?> dismissed = const {}}) =>
      _dismissedDays.set({
        if (hidden.isNotEmpty) 'archivados': _requestDateChanges(hidden),
        if (dismissed.isNotEmpty) 'descartados': _requestDateChanges(dismissed),
      }, SetOptions(merge: true));

  static Map<String, DateTime> _requestDates(Object? raw) => {
        for (final e in ((raw as Map?) ?? const {}).entries)
          if (e.value is Timestamp) '${e.key}': (e.value as Timestamp).toDate(),
      };

  static Map<String, Object> _requestDateChanges(Map<String, DateTime?> changes) => {
        for (final e in changes.entries)
          e.key: e.value == null ? FieldValue.delete() : Timestamp.fromDate(e.value!),
      };

  // ---------- Chat con clientes ----------

  CollectionReference<Map<String, dynamic>> get _chats => _db.collection('chats');

  /// La conversación del cliente (null si todavía no hay mensajes).
  Stream<ChatThread?> chat(String customerId) => _chats
      .doc(customerId)
      .snapshots()
      .map((s) => s.exists ? ChatThread.fromMap(s.id, s.data()!) : null);

  /// Todas las conversaciones, la más reciente primero. Solo el dueño.
  Stream<List<ChatThread>> allChats() => _chats.snapshots().map((s) => [
        for (final d in s.docs) ChatThread.fromMap(d.id, d.data()),
      ]..sort((a, b) => (b.lastAt ?? DateTime(2100)).compareTo(a.lastAt ?? DateTime(2100))));

  /// Los mensajes de una conversación (los últimos [limit]), del más viejo al más nuevo.
  /// Con includeMetadataChanges se sabe cuáles siguen en el celular esperando señal.
  Stream<List<ChatMessage>> chatMessages(String customerId, {int limit = 300}) => _chats
      .doc(customerId)
      .collection('messages')
      .orderBy('at', descending: true)
      .limit(limit)
      .snapshots(includeMetadataChanges: true)
      .map((s) => [
            for (final d in s.docs.reversed)
              ChatMessage.fromMap(d.id, d.data(), pending: d.metadata.hasPendingWrites),
          ]);

  /// Manda un mensaje. Se guarda primero en el celular (sale luego luego en la
  /// conversación) y se sube en cuanto hay señal. El Future termina cuando ya se
  /// subió; si el servidor lo rechaza, falla. [replyTo]: el mensaje que se contesta.
  /// En la misma escritura va el contador de mensajes seguidos del cliente (ver
  /// firestore.rules → sumaUnMensaje): el cliente suma 1 y el dueño lo regresa a 0.
  Future<void> sendChatMessage(String customerId, String text,
      {required bool fromOwner, ChatReply? replyTo}) async {
    final chat = _chats.doc(customerId);
    final message = chat.collection('messages').doc();
    Future<void> write({required bool withReply}) => (_db.batch()
          ..set(message, {
            'from': fromOwner ? 'dueno' : 'cliente',
            'text': text,
            'by': currentUid,
            'at': FieldValue.serverTimestamp(),
            if (withReply && replyTo != null) 'replyTo': replyTo.toMap(),
          })
          ..set(
            chat,
            fromOwner
                ? {'seguidos': 0}
                : {'seguidos': FieldValue.increment(1), 'ultimoDelCliente': message.id},
            SetOptions(merge: true),
          ))
        .commit();
    try {
      await write(withReply: true);
    } on FirebaseException catch (e) {
      // Si el servidor todavía no conoce las respuestas (reglas sin desplegar),
      // el mensaje sale igual, nomás sin la cita.
      if (replyTo == null || e.code != 'permission-denied') rethrow;
      await write(withReply: false);
    }
  }

  /// Ya leí la conversación: se quita el numerito y el otro ve "Visto".
  Future<void> markChatRead(String customerId, {required bool asOwner}) => _chats.doc(customerId).update({
        if (asOwner) ...{'unreadOwner': 0, 'ownerReadAt': FieldValue.serverTimestamp()}
        else ...{'unreadCustomer': 0, 'customerReadAt': FieldValue.serverTimestamp()},
      });

  // ---------- Mercadito ----------
  //
  // Todo se escribe directo en Firestore (sin funciones del servidor): si no hay
  // señal, Firestore lo guarda en el celular o la tablet y lo sube solo después.
  // Por eso quien llama NO debe esperar (await) estas escrituras para seguir:
  // sin señal, el Future no termina hasta que vuelve el internet.

  CollectionReference<Map<String, dynamic>> get _markets => _db.collection('markets');
  CollectionReference<Map<String, dynamic>> get _marketSales => _db.collection('marketSales');

  /// El mercadito abierto ahorita (o null). Sin señal, sale de lo guardado.
  Stream<Market?> openMarket() => _markets.where('open', isEqualTo: true).snapshots().map((s) {
        final list = s.docs.map((d) => Market.fromMap(d.id, d.data())).toList()
          ..sort((a, b) => b.date.compareTo(a.date));
        return list.isEmpty ? null : list.first;
      });

  /// Los últimos mercaditos, el más nuevo primero.
  Stream<List<Market>> recentMarkets({int limit = 8}) => _markets
      .orderBy('date', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => Market.fromMap(d.id, d.data())).toList());

  /// Mercaditos de [fromDate] hasta antes de [toDate] (para el Historial).
  Stream<List<Market>> marketsBetween(String fromDate, String toDate) => _markets
      .where('date', isGreaterThanOrEqualTo: fromDate)
      .where('date', isLessThan: toDate)
      .snapshots()
      .map((s) => s.docs.map((d) => Market.fromMap(d.id, d.data())).toList());

  DocumentReference<Map<String, dynamic>> get _marketConfig => _db.collection('config').doc('mercadito');

  /// Lo que se vende solo en el mercadito (el café). Va en su propio documento,
  /// fuera del catálogo, para que los clientes no lo vean en los pedidos.
  Stream<List<MarketExtra>> marketExtras() => _marketConfig.snapshots().map((s) => marketExtrasFrom(s.data()));

  /// Guarda esa lista. Sin await, igual que lo demás del mercadito.
  Future<void> saveMarketExtras(List<MarketExtra> list) =>
      _marketConfig.set({'extras': [for (final x in list) x.toMap()]}, SetOptions(merge: true));

  /// Precios fijos del mercadito (id del pan → precio), aparte de los de
  /// domicilio. Ver marketPricesFrom en logic/market.dart.
  Stream<Map<String, double>> marketPrices() =>
      _marketConfig.snapshots().map((s) => marketPricesFrom(s.data()));

  /// Pone (o quita, con null) el precio fijo de un pan en el mercadito. Sin
  /// await, igual que lo demás del mercadito.
  Future<void> setMarketPrice(String productId, double? price) => _marketConfig.set({
        'precios': {productId: price ?? FieldValue.delete()},
      }, SetOptions(merge: true));

  /// Abre un mercadito con lo que llevas. Regresa su id (ya se puede usar
  /// aunque todavía no se suba).
  String openNewMarket({required String date, required String place, required List<MarketItem> items}) {
    final ref = _markets.doc();
    _quiet(ref.set({
      'date': date,
      'place': place.trim(),
      'open': true,
      'items': [for (final i in items) i.toMap()],
      'openedAt': FieldValue.serverTimestamp(),
    }));
    return ref.id;
  }

  /// Cambia lo que llevas (por ejemplo, te trajeron más panes) o el lugar.
  Future<void> updateMarket(String id, {required List<MarketItem> items, required String place}) =>
      _markets.doc(id).update({'items': [for (final i in items) i.toMap()], 'place': place.trim()});

  /// Cierra el mercadito: la tablet deja de vender y pasa al Historial.
  Future<void> closeMarket(String id) =>
      _markets.doc(id).update({'open': false, 'closedAt': FieldValue.serverTimestamp()});

  /// Lo vuelve a abrir (si se cerró por error).
  Future<void> reopenMarket(String id) => _markets.doc(id).update({'open': true});

  /// Borra un mercadito y sus ventas (por ejemplo, uno de prueba).
  Future<void> deleteMarket(String id) async {
    final sales = await _marketSales.where('marketId', isEqualTo: id).get();
    final refs = [...sales.docs.map((d) => d.reference), _markets.doc(id)];
    for (var i = 0; i < refs.length; i += 400) {
      final batch = _db.batch();
      for (final r in refs.skip(i).take(400)) {
        batch.delete(r);
      }
      await batch.commit();
    }
  }

  /// Ventas de un mercadito, en vivo, con las que todavía no se suben marcadas
  /// como pendientes. También dice si se está trabajando sin señal.
  Stream<({List<MarketSale> sales, bool offline})> marketSales(String marketId) => _marketSales
      .where('marketId', isEqualTo: marketId)
      .snapshots(includeMetadataChanges: true)
      .map((s) => (
            sales: [
              for (final d in s.docs) MarketSale.fromMap(d.id, d.data(), pending: d.metadata.hasPendingWrites),
            ]..sort((a, b) => (b.at ?? DateTime(2100)).compareTo(a.at ?? DateTime(2100))),
            offline: s.metadata.isFromCache,
          ));

  /// Ventas de mercadito de [fromDate] hasta antes de [toDate] (Historial).
  Stream<List<MarketSale>> marketSalesBetween(String fromDate, String toDate) => _marketSales
      .where('date', isGreaterThanOrEqualTo: fromDate)
      .where('date', isLessThan: toDate)
      .snapshots()
      .map((s) => s.docs.map((d) => MarketSale.fromMap(d.id, d.data())).toList());

  /// Todas las ventas del mercadito (para la pantalla de Ventas). Solo el dueño.
  Stream<List<MarketSale>> allMarketSales() =>
      _marketSales.snapshots().map((s) => s.docs.map((d) => MarketSale.fromMap(d.id, d.data())).toList());

  /// Todos los mercaditos (para ver cuánto se vendió de lo que llevaste).
  Stream<List<Market>> allMarkets() =>
      _markets.snapshots().map((s) => s.docs.map((d) => Market.fromMap(d.id, d.data())).toList());

  /// Id para una venta nueva (se crea en la tablet, sin preguntarle al servidor).
  String newMarketSaleId() => _marketSales.doc().id;

  /// Guarda una venta. Sin señal se queda en la tablet y se sube sola después:
  /// no hay que esperar el Future para seguir vendiendo.
  Future<void> saveMarketSale({
    required String id,
    required Market market,
    required List<OrderItem> items,
    required double total,
    required MarketPay pay,
    double? received,
  }) =>
      _marketSales.doc(id).set({
        'marketId': market.id,
        'date': market.date,
        'items': [for (final i in items) i.toSaleMap()],
        'pieces': items.fold<int>(0, (s, i) => s + i.qty),
        'total': total,
        'paymentMethod': pay.name,
        'received': received,
        'by': currentUid,
        'at': Timestamp.now(),
        'createdAt': FieldValue.serverTimestamp(),
        'cancelled': false,
      });

  /// Cancela una venta (se equivocaron): sus panes vuelven a estar disponibles.
  /// Solo el dueño la puede volver a poner ([cancelled] = false).
  Future<void> setMarketSaleCancelled(String id, bool cancelled) => _marketSales.doc(id).update({
        'cancelled': cancelled,
        'cancelledAt': cancelled ? FieldValue.serverTimestamp() : null,
      });

  /// Cuentas que abren directo la caja del mercadito (la tablet del puesto).
  Stream<List<({String uid, String email, String name})>> cajaAccounts() => _db
      .collection('users')
      .where('role', isEqualTo: 'caja')
      .snapshots()
      .map((s) => [
            for (final d in s.docs)
              (uid: d.id, email: d.data()['email'] as String? ?? '', name: d.data()['name'] as String? ?? ''),
          ]);

  /// Hace (o deja de hacer) caja del mercadito a la cuenta con ese correo.
  /// Si no existe y se da [password], el servidor la crea. Si no existe y no hay
  /// contraseña, lanza [RejectedByServer] con code 'sin-cuenta'.
  Future<void> setCajaAccount(String email, {String? password, bool remove = false}) async {
    try {
      await FirebaseFunctions.instance.httpsCallable('asignarCaja').call<Object?>({
        'email': email.trim(),
        if (password != null && password.isNotEmpty) 'password': password,
        if (remove) 'quitar': true,
      });
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'not-found') {
        throw const RejectedByServer(
            'Falta publicar esta opción en el servidor (el comando de Cloud Shell que viene en el PR).');
      }
      final noAccount = e.details is Map && (e.details as Map)['sinCuenta'] == true;
      throw RejectedByServer(e.message ?? 'No se pudo guardar.', code: noAccount ? 'sin-cuenta' : e.code);
    }
  }

  /// Escritura que no se espera: si falla, solo queda en el registro.
  void _quiet(Future<void> f) => unawaited(f.catchError((Object e) => debugPrint('Firestore: $e')));

  // ---------- Reparto en vivo ----------

  DocumentReference<Map<String, dynamic>> get _tracking =>
      _db.collection('tracking').doc('current');

  /// Ubicación del repartidor. El cliente solo la puede leer si tiene pedido ese día;
  /// si no, el stream da error de permisos.
  Stream<TrackingInfo> tracking() =>
      _tracking.snapshots().map((s) => TrackingInfo.fromMap(s.data()));

  Future<void> startTracking({
    required String date,
    required List<String> viewers,
    required int alertMeters,
  }) =>
      _tracking.set({
        'active': true,
        'date': date,
        'viewers': viewers,
        'alertMeters': alertMeters,
        'lat': null,
        'lng': null,
        'startedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });

  /// [eta]: minutos estimados para llegar con cada cliente (por uid).
  Future<void> updateTrackingPosition(double lat, double lng, {Map<String, int>? eta}) =>
      _tracking.update({
        'lat': lat,
        'lng': lng,
        'updatedAt': FieldValue.serverTimestamp(),
        'eta': ?eta,
        if (eta != null) 'etaAt': FieldValue.serverTimestamp(),
      });

  Future<void> updateTrackingViewers(List<String> viewers) =>
      _tracking.update({'viewers': viewers});

  /// Cuántas entregas faltan antes de la de cada cliente (lo ve en su mapa).
  Future<void> updateTrackingAhead(Map<String, int> ahead, {Map<String, int>? eta}) =>
      _tracking.update({
        'ahead': ahead,
        'eta': ?eta,
        if (eta != null) 'etaAt': FieldValue.serverTimestamp(),
      });

  /// Termina el reparto y borra la ubicación.
  Future<void> stopTracking() => _tracking.set({
        'active': false,
        'eta': <String, int>{},
        'viewers': <String>[],
        'lat': null,
        'lng': null,
        'updatedAt': FieldValue.serverTimestamp(),
      });

  String get currentUid => FirebaseAuth.instance.currentUser!.uid;
}

/// El envío que calculó el servidor no es el que vio el cliente (por ejemplo, el
/// dueño cambió el precio por km mientras pedía). El pedido NO se hizo.
class ShippingChanged implements Exception {
  /// El envío bueno, en pesos.
  final int fee;
  const ShippingChanged(this.fee);

  @override
  String toString() => 'El envío ahora es de \$$fee';
}

/// El servidor no aceptó la acción (por ejemplo, ya no hay cupo). [message] es para la persona.
class RejectedByServer implements Exception {
  final String message;

  /// Para distinguir algunos casos (por ejemplo 'sin-cuenta').
  final String? code;
  const RejectedByServer(this.message, {this.code});

  @override
  String toString() => message;
}

/// El servidor no dejó pedir porque la app no está al día. [kind] dice qué le
/// falta: 'mejora', 'apk', 'web' o 'vieja' (ver functions/index.js → faltaActualizar).
class NeedsUpdate extends RejectedByServer {
  final String kind;
  const NeedsUpdate(super.message, this.kind) : super(code: 'actualizar');
}
