// Avisos automáticos de pedidos.
// - Pedido nuevo → aviso al dueño (a los celulares de su cuenta, ver avisarDueno).
// - Cambio de estado → aviso al cliente que hizo el pedido.
// - Repartidor cerca → aviso al cliente (una sola vez por pedido).
// - Mensaje del chat → aviso al dueño (si escribe un cliente) o al cliente (si contesta el dueño).
// Cupos de pan por día:
// - hacerPedido: el cliente pide por aquí; se revisa el cupo y se aparta en un solo paso.
// - recontarCupo*: cuando un pedido se cancela, se borra o cambia, se recuenta el día.
const { onDocumentCreated, onDocumentUpdated, onDocumentWritten, onDocumentDeleted } = require('firebase-functions/v2/firestore');
const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { setGlobalOptions, logger } = require('firebase-functions/v2');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue, FieldPath, Timestamp } = require('firebase-admin/firestore');
const { getMessaging } = require('firebase-admin/messaging');
const { getStorage } = require('firebase-admin/storage');
const { faltaActualizar, versionesPublicadas, MENSAJES: MENSAJES_VERSION } = require('./version');

initializeApp();

// Tope de copias de cada función corriendo a la vez. Si alguien manda miles de
// peticiones de golpe, no se multiplican los servidores (ni el cobro): las de más esperan
// o fallan. Para una panadería, 10 alcanza de sobra (cada copia atiende muchas a la vez).
setGlobalOptions({ maxInstances: 10 });

// App Check en las funciones que llama la app (hacerPedido, cambiarDireccion, moverDia, mandarRecuperacion).
// Fase 1 y 2 (monitoreo): false. Se aceptan todas, pero cada llamada deja en el registro
// si traía el "pase" de la app original o no (busca "appcheck" en los registros).
// Fase 3: true, cuando casi todos tengan la APK nueva. Sin pase válido, se rechaza.
const EXIGIR_APP_CHECK = false;

function anotarPase(funcion, req) {
  logger.info('appcheck', { funcion, pase: req.app ? 'valido' : 'sin-pase' });
}

const STATUS_TEXT = {
  confirmado: 'Tu pedido está confirmado.',
  enCamino: 'Tu pedido va en camino.',
  entregado: 'Tu pedido fue entregado. ¡Buen provecho!',
  cancelado: 'Tu pedido fue cancelado. Escríbenos si tienes dudas.',
};

// Dirección de la versión web (Firebase Hosting).
const PAGINA_WEB = 'https://panaderoso.web.app';

exports.avisoPedidoNuevo = onDocumentCreated('orders/{id}', async (event) => {
  const o = event.data?.data();
  // Los pedidos a mano los anota el mismo dueño: no hace falta avisarle.
  if (!o || o.manual === true) return;
  const piezas = (o.items || []).reduce((s, i) => s + (i.qty || 0), 0);
  await avisarDueno(`Pedido nuevo de ${o.customerName}`,
    `${piezas} piezas para el ${String(o.deliveryDate).slice(0, 10)} a las ${o.slot}`
      + `${o.puntoEntrega ? ` (${o.puntoEntrega})` : ''} · ${o.paymentMethod}`
      + (o.saldoUsado > 0 ? ` · usó ${pesos(o.saldoUsado)} de saldo a favor` : ''));
});

exports.avisoCambioDeEstado = onDocumentUpdated('orders/{id}', async (event) => {
  const before = event.data?.before.data();
  const after = event.data?.after.data();
  if (!before || !after || before.status === after.status || !after.customerId) return;
  const text = STATUS_TEXT[after.status];
  if (!text) return;

  // Al picarle "Empezar a repartir" los pedidos pasan a "en camino", pero a
  // esos clientes ya les llega el aviso de "¡Ya salimos a repartir!"
  // (avisoSalidaReparto); así no les llegan dos avisos.
  if (after.status === 'enCamino') {
    const t = (await getFirestore().collection('tracking').doc('current').get()).data();
    if (t && t.active && t.date === after.deliveryDate) return;
  }

  await avisarCliente(after.customerId, 'Panaderoso', text);
});

// El cliente subió la captura de su transferencia después de pedir (desde Mis pedidos).
exports.avisoCapturaSubida = onDocumentUpdated('orders/{id}', async (event) => {
  const before = event.data?.before.data();
  const after = event.data?.after.data();
  if (!before || !after || before.paymentProofPath || typeof after.paymentProofPath !== 'string') return;
  await avisarDueno(`🧾 ${after.customerName} subió su captura`,
    `De su pedido del ${String(after.deliveryDate).slice(0, 10)} a las ${after.slot}. Revísala en Pedidos.`);
});

// Cuando el dueño le pica "Empezar a repartir": avisa a TODOS los clientes con
// pedido pendiente ese día (confirmado o no), en Android y en la versión web.
// Solo una vez por día, aunque pause y vuelva a empezar.
exports.avisoSalidaReparto = onDocumentWritten('tracking/current', async (event) => {
  const before = event.data?.before.data();
  const t = event.data?.after.data();
  if (!t || !t.active || !t.date || (before && before.active)) return;

  const db = getFirestore();
  const dia = db.collection('deliveryDays').doc(t.date);
  let punto = null;
  const yaAvisado = await db.runTransaction(async (tx) => {
    const d = await tx.get(dia);
    punto = puntoDelDia(d);
    if (d.exists && d.get('salidaAvisada') === true) return true;
    tx.set(dia, { salidaAvisada: true }, { merge: true });
    return false;
  });
  if (yaAvisado) return;

  const pedidos = await db.collection('orders')
    .where('deliveryDate', '==', t.date)
    .where('status', 'in', PENDIENTES)
    .get();
  const clientes = [...new Set(pedidos.docs.map((d) => d.get('customerId')).filter(Boolean))];
  // Los que eligieron "Entrega especial en Acuity" en un día a domicilio: a dónde va lo suyo.
  const lugarDe = {};
  for (const p of pedidos.docs) if (p.get('puntoEntrega')) lugarDe[p.get('customerId')] = p.get('puntoEntrega');
  const cuerpo = (uid) => {
    const lugar = punto ? punto.name : lugarDe[uid];
    return lugar
      ? `Vamos en camino a ${lugar} con tu pan. Toca para ver en el mapa por dónde vamos.`
      : 'Tu pan va en camino. Toca para ver en el mapa por dónde va.';
  };
  await Promise.all(clientes.map((uid) => avisarCliente(uid, '¡Ya salimos a repartir! 🥐', cuerpo(uid)).catch((e) => logger.warn('aviso salida', uid, e))));
  logger.info('aviso salida', { dia: t.date, clientes: clientes.length });
});

// Cada vez que el repartidor manda su ubicación (más o menos cada 30 m recorridos),
// revisa los pedidos pendientes del día y avisa a quien ya está cerca.
exports.avisoRepartidorCerca = onDocumentUpdated('tracking/current', async (event) => {
  const t = event.data?.after.data();
  if (!t || !t.active || typeof t.lat !== 'number' || typeof t.lng !== 'number' || !t.date) return;
  const radio = t.alertMeters || 1000;

  const db = getFirestore();
  const pedidos = await db.collection('orders')
    .where('deliveryDate', '==', t.date)
    .where('status', 'in', ['recibido', 'confirmado', 'enCamino'])
    .get();

  for (const doc of pedidos.docs) {
    const o = doc.data();
    if (o.puntoEntrega) {
      // Día especial o entrega especial que eligió (Acuity): "ya casi llego" y,
      // al estar en el lugar, "ya llegué".
      if (o.llegadaAvisada || typeof o.lat !== 'number' || typeof o.lng !== 'number') continue;
      const m = distanciaMetros(t.lat, t.lng, o.lat, o.lng);
      if (m <= LLEGADA_METROS) {
        await avisarLlegada(t.date, o.puntoEntrega);
      } else if (m <= radio && !o.nearNotified) {
        await doc.ref.update({ nearNotified: true });
        await avisarCliente(o.customerId, `¡Ya casi llegamos a ${o.puntoEntrega}! 🥐`,
          `Estamos muy cerca de ${o.puntoEntrega}. Ve preparándote para recoger tu pan.`);
      }
      continue;
    }
    if (o.nearNotified || !o.customerId) continue; // sin cuenta (anotado a mano): no hay a quién avisar
    let { lat, lng } = o;
    if (typeof lat !== 'number' || typeof lng !== 'number') {
      // Pedido de antes del mapa: usar la casa marcada en el perfil.
      const u = await db.collection('users').doc(o.customerId).get();
      lat = u.get('lat');
      lng = u.get('lng');
      if (typeof lat !== 'number' || typeof lng !== 'number') continue;
    }
    const metros = distanciaMetros(t.lat, t.lng, lat, lng);
    if (metros > radio) continue;

    // Marcar primero para no mandar el aviso dos veces.
    await doc.ref.update({ nearNotified: true });
    await avisarCliente(o.customerId, '¡Tu pan está por llegar! 🥐',
      'El repartidor ya está muy cerca de tu casa. Ve preparándote para recibirlo.');
  }
});

// ---------------------------------------------------------------------------
// Días especiales: entrega en un solo lugar (FIME, …)
// ---------------------------------------------------------------------------
// deliveryDays/{fecha}.punto = { name, lat, lng, notes }. Los pedidos de ese día
// llevan la ubicación del lugar, `puntoEntrega` con su nombre, envío 0 y sin pan
// de bienvenida (sí cuentan para la tarjeta de lealtad).

// A cuántos metros del lugar se considera que ya llegó el repartidor.
const LLEGADA_METROS = 150;

function puntoDelDia(dia) {
  return puntoValido(dia && dia.exists ? dia.get('punto') : null);
}

function puntoValido(p) {
  if (!p || typeof p !== 'object') return null;
  const name = texto(p.name, 80);
  if (!name || typeof p.lat !== 'number' || typeof p.lng !== 'number') return null;
  return { name, lat: p.lat, lng: p.lng, notes: texto(p.notes, 300) };
}

// Entrega especial que el cliente elige cualquier día a domicilio (por ejemplo
// "Entrega especial en Acuity"): uno de los lugares guardados del dueño
// (config/puntos.lista) que tenga `clientes: true`. Null si no existe o ya está
// apagado. Esos pedidos van igual que los de un día especial: con el lugar,
// `puntoEntrega`, envío 0 y sin pan de bienvenida.
async function puntoParaClientes(db, nombre) {
  const buscado = sinAcentos(texto(nombre, 80));
  if (!buscado) return null;
  const lista = (await db.collection('config').doc('puntos').get()).get('lista');
  for (const p of Array.isArray(lista) ? lista : []) {
    if (!p || p.clientes !== true) continue;
    const punto = puntoValido(p);
    if (punto && sinAcentos(punto.name) === buscado) return punto;
  }
  return null;
}

// "Ya llegué a FIME": a cada cliente del día con pedido pendiente, una sola vez.
// Con [lugar] (llegó solo, por GPS) solo a los de ese lugar: un día a domicilio
// puede traer pedidos de "Entrega especial en Acuity" y de otro lugar.
async function avisarLlegada(date, lugar = null) {
  const db = getFirestore();
  const pedidos = await db.collection('orders')
    .where('deliveryDate', '==', date)
    .where('status', 'in', PENDIENTES)
    .get();
  const avisar = [];
  for (const doc of pedidos.docs) {
    const o = doc.data();
    if (!o.puntoEntrega) continue;
    if (lugar && sinAcentos(o.puntoEntrega) !== sinAcentos(lugar)) continue;
    // Marcar en transacción para no mandar dos veces el mismo aviso.
    const toca = await db.runTransaction(async (tx) => {
      const d = await tx.get(doc.ref);
      if (!d.exists || d.get('llegadaAvisada') === true) return false;
      tx.update(doc.ref, { llegadaAvisada: true, nearNotified: true });
      return true;
    });
    if (toca) avisar.push(o);
  }
  // El botón "Ya llegué" del día especial se queda como hecho (solo si es su lugar).
  const dia = await db.collection('deliveryDays').doc(date).get();
  const delDia = puntoDelDia(dia);
  if (dia.exists && (!lugar || (delDia && sinAcentos(delDia.name) === sinAcentos(lugar)))) {
    await dia.ref.set({ llegue: true }, { merge: true });
  }
  await Promise.all(avisar.map((o) => avisarCliente(o.customerId, `¡Ya llegamos a ${o.puntoEntrega}! 📍`,
    `Tu pan ya está en ${o.puntoEntrega}. Pasa a recogerlo.`).catch((e) => logger.warn('aviso llegada', o.customerId, e))));
  logger.info('aviso llegada', { dia: date, clientes: avisar.length });
}

// El dueño le picó "Ya llegué" en la app.
exports.avisoLlegadaPunto = onDocumentUpdated('deliveryDays/{date}', async (event) => {
  const antes = event.data?.before.data();
  const despues = event.data?.after.data();
  if (!despues || despues.llegue !== true || (antes && antes.llegue === true)) return;
  await avisarLlegada(event.params.date);
});

// Un token de FCM es largo (unas 150 letras, con ":"). Las versiones anteriores de la
// app de Android guardaban por error el "FID" del celular (22 letras), que no sirve
// como token: FCM lo rechaza y el aviso no llegaba. Esos se quitan de la cuenta.
function esTokenFcm(t) {
  return typeof t === 'string' && t.length > 64;
}

// Errores de FCM que quieren decir "este token ya no sirve, bórralo".
function tokenMuerto(error) {
  if (!error) return false;
  const code = error.code || '';
  return code === 'messaging/registration-token-not-registered'
    || code === 'messaging/invalid-registration-token'
    || (code === 'messaging/invalid-argument' && /token/i.test(error.message || ''));
}

// Manda un aviso a todos los celulares de un cliente. Regresa true si le llegó a
// por lo menos uno. Limpia los tokens que ya no sirven y, si no le queda ninguno,
// marca pushOk = false para que el dueño vea 🔕 (la app lo vuelve a poner en true
// sola en cuanto el cliente la abre con los avisos prendidos).
// extra (opcional): { data, tag } → datos para la app (p. ej. abrir el chat al tocar el aviso)
// y "tag" de Android (los avisos con el mismo tag se reemplazan en vez de amontonarse).
async function avisarCliente(uid, title, body, extra = {}) {
  // Pedido anotado a mano por el dueño (sin cuenta): no hay a quién avisarle.
  if (typeof uid !== 'string' || !uid || uid.includes('/')) return false;
  const userRef = getFirestore().collection('users').doc(uid);
  const user = await userRef.get();
  if (!user.exists) return false;
  const guardados = user.get('fcmTokens') || [];
  const tokens = [...new Set(guardados.filter(esTokenFcm))];
  const quitar = guardados.filter((t) => !esTokenFcm(t));

  let llego = false;
  if (tokens.length > 0) {
    const res = await getMessaging().sendEachForMulticast({
      tokens,
      notification: { title, body },
      ...(extra.data ? { data: extra.data } : {}),
      android: {
        priority: 'high',
        notification: { sound: 'default', ...(extra.tag ? { tag: extra.tag } : {}) },
      },
      // App de iPhone: con sonido, y los avisos con el mismo tag se reemplazan.
      apns: {
        ...(extra.tag ? { headers: { 'apns-collapse-id': String(extra.tag).slice(0, 64) } } : {}),
        payload: { aps: { sound: 'default' } },
      },
      // Versión web (iPhone): el ícono del oso y, al tocar el aviso, abrir la app.
      webpush: {
        notification: { icon: `${PAGINA_WEB}/icons/Icon-192.png` },
        fcmOptions: { link: `${PAGINA_WEB}/` },
      },
    });
    res.responses.forEach((r, i) => {
      if (r.success) return;
      if (tokenMuerto(r.error)) {
        quitar.push(tokens[i]);
      } else {
        // Otro error (FCM caído, credenciales...): se deja el token y queda en el registro.
        logger.warn('aviso no enviado', { uid, code: r.error?.code, message: r.error?.message });
      }
    });
    llego = res.successCount > 0;
  }

  const cambios = {};
  if (quitar.length) cambios.fcmTokens = FieldValue.arrayRemove(...quitar);
  const vivos = tokens.filter((t) => !quitar.includes(t));
  if (vivos.length === 0 && user.get('pushOk') !== false) cambios.pushOk = false;
  if (Object.keys(cambios).length) {
    await userRef.update(cambios).catch((e) => logger.warn('limpiar tokens', uid, e));
  }
  if (!llego) logger.info('aviso sin llegar', { uid, tokens: tokens.length, vivos: vivos.length });
  return llego;
}

// Aviso al dueño: a los celulares donde tiene abierta su cuenta (users con role "dueno").
async function avisarDueno(title, body, extra = {}) {
  const duenos = await getFirestore().collection('users').where('role', '==', 'dueno').get();
  const llego = await Promise.all(duenos.docs.map((d) => avisarCliente(d.id, title, body, extra)));
  if (!llego.some(Boolean)) logger.warn('el aviso al dueño no llegó a ningún celular', { cuentas: duenos.size });
}

// Distancia en metros, en línea recta (haversine). Igual que lib/logic/geo.dart.
// Piezas que cuentan para el envío (el % que paga, el envío gratis, el pedido mínimo
// lejos y el descuento de pedido grande). Igual que ShippingRules.countedPieces en
// lib/logic/shipping.dart: los panes de shipping.countProductIds o, si no eligió
// ninguno, chocolatín y croissants. Las donas y mantecadas no; los regalados tampoco.
function cuentaParaEnvio(config, item) {
  const ids = Array.isArray((config.shipping || {}).countProductIds)
    ? config.shipping.countProductIds.filter((x) => typeof x === 'string' && x) : [];
  return ids.length ? ids.includes(item.productId) : /chocolat|croissant|cuernito/.test(sinAcentos(item.name));
}

function piezasEnvio(config, items) {
  let n = 0;
  for (const it of items || []) {
    if (it.regalo || !(Number(it.qty) > 0)) continue;
    if (cuentaParaEnvio(config, it)) n += Number(it.qty) || 0;
  }
  return n;
}

// Nombres de los panes del pedido que no cuentan ("Donas").
function nombresQueNoCuentan(config, items) {
  const out = [];
  for (const it of items || []) {
    if (it.regalo || !(Number(it.qty) > 0) || cuentaParaEnvio(config, it)) continue;
    if (!out.includes(it.name)) out.push(it.name);
  }
  return out;
}

// "Donas no cuentan", "Donas y Mantecadas no cuentan". Igual que notCountedPhrase en Dart.
function noCuentan(nombres) {
  const lista = nombres.length === 1 ? nombres[0]
    : `${nombres.slice(0, -1).join(', ')} y ${nombres[nombres.length - 1]}`;
  const plural = nombres.length > 1 || sinAcentos(nombres[0]).trim().endsWith('s');
  return `${lista} no ${plural ? 'cuentan' : 'cuenta'}`;
}

// Costo de envío: igual que ShippingRules.quoteFor / feeForTrip en lib/logic/shipping.dart.
// km de ida (línea recta × roadFactor) × precio por km × parte que paga el cliente
// según piezas (solo las que cuentan, ver piezasEnvio), más el cobro extra por vivir
// lejos: desde shipping.farFromKm, shipping.farPerKm por cada km de más (aunque sean
// 6 piezas o más; desde farBigPieces piezas se multiplica por farBigShare). Todo
// redondeado hacia arriba a múltiplos de roundTo. 0 si está apagado o falta el
// punto de salida o la casa. Un pedido de puras donas (0 piezas que cuentan) paga
// como 1 pieza.
function costoEnvio(config, lat, lng, piezas) {
  const r = config.shipping || {};
  const baseLat = config.baseLat;
  const baseLng = config.baseLng;
  if (r.enabled !== true || piezas < 0) return 0;
  if (typeof baseLat !== 'number' || typeof baseLng !== 'number' || lat === null || lng === null) return 0;
  const porKm = typeof r.pricePerKm === 'number' ? r.pricePerKm : 2.8;
  const factor = typeof r.roadFactor === 'number' ? r.roadFactor : 1.3;
  const redondeo = typeof r.roundTo === 'number' && r.roundTo > 0 ? Math.round(r.roundTo) : 5;
  let rangos = Array.isArray(r.tiers) && r.tiers.length ? r.tiers
    : [{ minPieces: 1, customerShare: 1 }, { minPieces: 2, customerShare: 0.25 }, { minPieces: 6, customerShare: 0 }];
  rangos = [...rangos].sort((a, b) => a.minPieces - b.minPieces);
  let parte = 1;
  for (const t of rangos) if (piezas >= t.minPieces) parte = t.customerShare;
  const km = distanciaMetros(baseLat, baseLng, lat, lng) / 1000 * factor;
  if (!(km > 0)) return 0;
  const normal = Math.max(0, km * porKm * parte);
  let lejos = 0;
  const desde = r.farFromKm;
  const porKmExtra = typeof r.farPerKm === 'number' ? r.farPerKm : 0;
  if (typeof desde === 'number' && porKmExtra > 0 && km > desde) {
    const grande = typeof r.farBigPieces === 'number' && r.farBigPieces > 0 && piezas >= r.farBigPieces;
    const parteGrande = typeof r.farBigShare === 'number' ? Math.min(1, Math.max(0, r.farBigShare)) : 0.5;
    lejos = Math.max(0, (km - desde) * porKmExtra * (grande ? parteGrande : 1));
  }
  const bruto = normal + lejos;
  if (!(bruto > 0)) return 0;
  return Math.min(10000, Math.ceil((bruto - 1e-9) / redondeo) * redondeo);
}

// Zona de reparto: igual que ShippingRules.limitFor en lib/logic/shipping.dart.
// Regresa el mensaje para el cliente si el pedido a domicilio no se puede hacer
// (la casa queda más lejos de shipping.maxKm, o está a shipping.minPiecesFromKm o
// más y trae menos de shipping.minPieces piezas), o null si sí se puede. Aplica
// aunque el cobro de envío esté apagado. Sin punto de salida o sin la casa en el
// mapa no se puede medir y no se detiene el pedido. [piezas] son las que cuentan
// (piezasEnvio) y [sinContar] los nombres de los panes que no cuentan.
function limiteEnvio(config, lat, lng, piezas, sinContar = []) {
  const r = config.shipping || {};
  const baseLat = config.baseLat;
  const baseLng = config.baseLng;
  if (typeof baseLat !== 'number' || typeof baseLng !== 'number' || lat === null || lng === null) return null;
  const factor = typeof r.roadFactor === 'number' ? r.roadFactor : 1.3;
  const km = distanciaMetros(baseLat, baseLng, lat, lng) / 1000 * factor;
  const kmTexto = (v) => {
    const x = Math.round(v * 10) / 10;
    return `${Number.isInteger(x) ? x : x.toFixed(1)} km`;
  };
  if (typeof r.maxKm === 'number' && r.maxKm > 0 && km > r.maxKm + 1e-9) {
    return `Tu dirección queda a ≈ ${kmTexto(km)} y por ahora llevamos a domicilio hasta ${kmTexto(r.maxKm)}.`
      + ' Escríbenos por WhatsApp y vemos cómo le hacemos.';
  }
  const desde = r.minPiecesFromKm;
  const minimo = typeof r.minPieces === 'number' ? Math.round(r.minPieces) : 0;
  if (typeof desde === 'number' && minimo > 1 && km >= desde - 1e-9 && piezas < minimo) {
    const faltan = minimo - piezas;
    const te = `Te falta${faltan === 1 ? '' : 'n'} ${faltan}.`
      + (sinContar.length ? ` ${noCuentan(sinContar)} para el mínimo.` : '');
    return desde <= 0
      ? `El pedido mínimo a domicilio es de ${minimo} piezas. ${te}`
      : `Tu dirección queda a ≈ ${kmTexto(km)}. Desde ${kmTexto(desde)}, el pedido mínimo es de ${minimo} piezas. ${te}`;
  }
  return null;
}

// A domicilio, ¿hace falta la casa en el mapa? Sí, si se cobra envío por distancia o
// hay zona de reparto. Regresa el mensaje para el cliente si falta, o null.
function faltaMapa(config, lat, lng) {
  const r = config.shipping || {};
  if (lat !== null && lng !== null) return null;
  if (typeof config.baseLat !== 'number' || typeof config.baseLng !== 'number') return null;
  const conZona = (typeof r.maxKm === 'number' && r.maxKm > 0)
    || (typeof r.minPiecesFromKm === 'number' && typeof r.minPieces === 'number' && r.minPieces > 1);
  if (r.enabled !== true && !conZona) return null;
  return 'Falta marcar tu casa en el mapa. En "Entregar en" edita tu dirección, márcala y vuelve a pedir.';
}

function distanciaMetros(lat1, lng1, lat2, lng2) {
  const rad = (d) => d * Math.PI / 180;
  const dLat = rad(lat2 - lat1);
  const dLng = rad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2
    + Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.sqrt(a));
}

// ---------------------------------------------------------------------------
// Cupos de pan por día
// ---------------------------------------------------------------------------
// deliveryDays/{fecha}.stock = { llave: límite }   ← lo pone el dueño
// dayStock/{fecha}.used      = { llave: apartados } ← solo lo escribe el servidor
// La llave junta los productos de la misma masa. Igual que lib/logic/stock.dart.
function stockKey(productId, product) {
  const g = String((product && product.stockGroup) || '').trim().toLowerCase();
  return g ? `g:${g}` : `p:${productId}`;
}

function stockLabel(productId, product) {
  const g = String((product && product.stockGroup) || '').trim();
  return g || (product && product.name) || 'ese producto';
}

// ---------------------------------------------------------------------------
// Sabores (donas: glaseado, chocolate, caramelo)
// ---------------------------------------------------------------------------
// products/{id}.sabores = ['Glaseado', 'Chocolate', 'Caramelo'] ← lo pone el dueño.
// Si nunca los tocó, las donas traen esos tres. Igual que lib/logic/flavors.dart.
// En el pedido: items[].sabores = { Chocolate: 2, Caramelo: 1 }, que suman qty.
// Todos los sabores comparten el cupo del pan (el cupo va por producto o masa).
const SABORES_DONA = ['Glaseado', 'Chocolate', 'Caramelo'];
const MAX_SABORES = 12;

function saboresDe(product) {
  const p = product || {};
  if (!Array.isArray(p.sabores)) return /\bdonas?\b/.test(sinAcentos(p.name)) ? SABORES_DONA : [];
  const vistos = new Set();
  const out = [];
  for (const s of p.sabores) {
    const n = typeof s === 'string' ? s.trim().replace(/\s+/g, ' ') : '';
    if (!n || n.length > 40 || vistos.has(sinAcentos(n))) continue;
    vistos.add(sinAcentos(n));
    out.push(n);
    if (out.length === MAX_SABORES) break;
  }
  return out;
}

// Los sabores que eligió, con el nombre como está en el catálogo. Tienen que sumar
// las piezas de ese pan. Si no manda ninguno (versión vieja de la app) se acepta
// vacío y el dueño ve esas piezas como "sin sabor elegido".
function saboresDelPedido(product, sabores, elegidos, qty) {
  const out = {};
  let suma = 0;
  for (const [nombre, n] of Object.entries(elegidos)) {
    const sabor = sabores.find((s) => sinAcentos(s) === sinAcentos(nombre));
    if (!sabor) {
      throw new HttpsError('failed-precondition',
        `Ya no hay ${product.name || 'ese pan'} de ${nombre}. Elige otro sabor.`);
    }
    out[sabor] = (out[sabor] || 0) + n;
    suma += n;
  }
  if (suma !== 0 && suma !== qty) {
    throw new HttpsError('invalid-argument', `Revisa los sabores de tus ${product.name || 'panes'}.`);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Promociones: tarjeta de lealtad y pan de bienvenida
// ---------------------------------------------------------------------------
// Igual que lib/logic/promos.dart. Aquí es donde de verdad se pone el pan gratis.
// - Lealtad: cada `meta` piezas compradas de los panes que suman (`suman`; si no
//   eligió ninguno, chocolatín y croissants), desde que salió la promo y sin contar
//   pedidos cancelados = 1 pan gratis, que va en el pedido que llega a la meta.
// - Bienvenida: 1 pan gratis en el primer pedido de la cuenta, si lleva al menos
//   `minimo` piezas. Uno por cuenta y uno por domicilio.
// Los panes regalados van en `items` con precio 0 y `regalo: 'lealtad' | 'bienvenida'`,
// así cuentan en el cupo del día y en la demanda para hornear.
function reglasPromo(config) {
  const p = config.promos || {};
  const entero = (v, def, min, max) => (typeof v === 'number' && Number.isFinite(v)
    ? Math.min(max, Math.max(min, Math.round(v))) : def);
  return {
    lealtad: p.loyaltyEnabled !== false,
    meta: entero(p.loyaltyGoal, 10, 2, 100),
    bienvenida: p.welcomeEnabled !== false,
    minimo: entero(p.welcomeMinPieces, 2, 1, 50),
    productoId: typeof p.giftProductId === 'string' ? p.giftProductId : '',
    // Panes que suman a la tarjeta. Vacío = chocolatín y croissants (donas no).
    suman: Array.isArray(p.loyaltyProductIds)
      ? p.loyaltyProductIds.filter((x) => typeof x === 'string' && x) : [],
  };
}

// Piezas de un pedido que suman a la tarjeta (los regalados nunca suman).
// Igual que loyaltyPiecesOf en lib/logic/promos.dart.
function piezasLealtad(reglas, items) {
  let n = 0;
  for (const it of items || []) {
    if (it.regalo) continue;
    const ok = reglas.suman.length
      ? reglas.suman.includes(it.productId)
      : /chocolat|croissant|cuernito/.test(sinAcentos(it.name));
    if (ok) n += Number(it.qty) || 0;
  }
  return n;
}

const sinAcentos = (s) => String(s || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');

// El pan que se regala: el que eligió el dueño o, si no, el chocolatín.
async function productoRegalo(db, reglas) {
  let doc = null;
  if (reglas.productoId) {
    const d = await db.collection('products').doc(reglas.productoId).get();
    if (d.exists) doc = d;
  } else {
    const todos = await db.collection('products').get();
    doc = todos.docs.find((d) => sinAcentos(d.get('name')).includes('chocolat')) || null;
  }
  if (!doc || doc.get('available') === false) return null;
  return { id: doc.id, data: doc.data() };
}

// Domicilio "en limpio" para comparar: sin acentos, mayúsculas ni signos.
const direccionLimpia = (s) => sinAcentos(s).replace(/[^a-z0-9]+/g, ' ').trim();

// Metros entre dos casas para considerarlas el mismo domicilio.
const MISMO_DOMICILIO_METROS = 25;

// ¿Otra cuenta ya recibió el pan de bienvenida en este domicilio?
async function domicilioYaRegalado(db, uid, lat, lng, direccion) {
  const limpia = direccionLimpia(direccion);
  const otros = await db.collection('promoClientes').where('bienvenida.activa', '==', true).get();
  return otros.docs.some((d) => {
    if (d.id === uid) return false;
    const b = d.get('bienvenida') || {};
    // Si el cliente cambió la dirección del pedido con regalo, también cuentan las otras.
    const lugares = [b, ...(Array.isArray(b.otras) ? b.otras : [])];
    return lugares.some((l) => {
      if (limpia.length >= 8 && l.direccion === limpia) return true;
      return lat !== null && lng !== null && typeof l.lat === 'number' && typeof l.lng === 'number'
        && distanciaMetros(lat, lng, l.lat, l.lng) < MISMO_DOMICILIO_METROS;
    });
  });
}

// Id de un reparto: la fecha ("2026-11-25") o, si ese día hay más de un
// reparto, la fecha con un número ("2026-11-25-2"). Los pedidos lo guardan en
// deliveryDate; el cupo y la ruta van por reparto.
const DIA_RE = /^\d{4}-\d{2}-\d{2}(-\d{1,2})?$/;

const texto = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');
const numeroONull = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : null);

// ---------------------------------------------------------------------------
// Saldo a favor
// ---------------------------------------------------------------------------
// Dinero del cliente que ya tiene la panadería (por ejemplo, transfirió dos veces).
// Lo pone el dueño en Clientes (función ajustarSaldo) y se descuenta solo en el
// siguiente pedido (hacerPedido); si sobra, se queda para después. Un doc por
// cliente en saldos/{uid}: { monto, movimientos: [...], actualizado }. Cada
// movimiento: { tipo: 'agregado' | 'quitado' | 'usado' | 'devuelto', monto (con
// signo), saldo (cómo quedó), nota, orderId, dia, fecha }. Solo lo escribe el
// servidor; el cliente ve el suyo y el dueño todos. Igual que lib/logic/credit.dart.
const SALDO_MAX = 20000;
const MAX_MOVIMIENTOS = 200;
const centavos = (x) => Math.round((Number(x) || 0) * 100) / 100;

function saldoDe(doc) {
  const m = doc && doc.exists ? Number(doc.get('monto')) : 0;
  return Number.isFinite(m) && m > 0 ? centavos(m) : 0;
}

// Lo que se usa del saldo en un pedido: todo lo que alcance, sin pasarse del total.
const saldoAUsar = (saldo, total) => centavos(Math.max(0, Math.min(saldo, total)));

// El doc del saldo con un movimiento más (y el monto nuevo).
function saldoConMovimiento(doc, monto, mov) {
  const lista = doc && doc.exists && Array.isArray(doc.get('movimientos')) ? doc.get('movimientos') : [];
  const limpio = Object.fromEntries(Object.entries(mov).filter(([, v]) => v !== undefined && v !== null && v !== ''));
  return {
    monto: centavos(monto),
    movimientos: [...lista, { ...limpio, monto: centavos(mov.monto), saldo: centavos(monto), fecha: Timestamp.now() }]
      .slice(-MAX_MOVIMIENTOS),
    actualizado: FieldValue.serverTimestamp(),
  };
}

// Cuánto saldo de este pedido falta por devolver: lo que se usó (según los
// movimientos que anotó el servidor, no lo que diga el pedido) menos lo ya devuelto.
function saldoPorDevolver(doc, orderId) {
  const lista = doc && doc.exists && Array.isArray(doc.get('movimientos')) ? doc.get('movimientos') : [];
  let n = 0;
  for (const m of lista) {
    if (m.orderId !== orderId) continue;
    if (m.tipo === 'usado' || m.tipo === 'devuelto') n -= Number(m.monto) || 0;
  }
  return centavos(Math.max(0, n));
}

// El dueño pone, ajusta o quita saldo a favor de un cliente.
// { uid, cambio (pesos; positivo agrega, negativo quita), nota } → { saldo }.
exports.ajustarSaldo = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('ajustarSaldo', req);
  const yo = req.auth && req.auth.uid;
  if (!(await esDueno(yo))) throw new HttpsError('permission-denied', 'Solo el dueño puede cambiar el saldo.');
  const d = req.data || {};
  const uid = d.uid;
  if (typeof uid !== 'string' || !uid || uid.includes('/')) {
    throw new HttpsError('invalid-argument', 'Falta el cliente.');
  }
  const cambio = centavos(d.cambio);
  if (typeof d.cambio !== 'number' || !Number.isFinite(d.cambio) || cambio === 0 || Math.abs(cambio) > SALDO_MAX) {
    throw new HttpsError('invalid-argument', 'Escribe una cantidad válida.');
  }
  const nota = texto(d.nota, 120);
  const db = getFirestore();
  const user = await db.collection('users').doc(uid).get();
  if (!user.exists) throw new HttpsError('failed-precondition', 'No encontramos a ese cliente (¿borró su cuenta?).');
  const ref = db.collection('saldos').doc(uid);
  const res = await db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const antes = saldoDe(doc);
    const despues = centavos(Math.min(SALDO_MAX, Math.max(0, antes + cambio)));
    const real = centavos(despues - antes);
    if (real === 0) return { saldo: antes, real };
    tx.set(ref, saldoConMovimiento(doc, despues, { tipo: real > 0 ? 'agregado' : 'quitado', monto: real, nota }));
    return { saldo: despues, real };
  });
  // Si le pusiste saldo, le llega un aviso (si quitas, no).
  if (res.real > 0) {
    await avisarCliente(uid, `💰 Tienes ${pesos(res.saldo)} a favor`,
      `${nota ? `${nota}. ` : ''}Se descuenta solo en tu siguiente pedido 🐻`, { tag: 'saldo' })
      .catch((e) => logger.warn('aviso de saldo', e));
  }
  return { saldo: res.saldo };
});

// "$50" o "$12.50".
const pesos = (x) => `$${Number.isInteger(centavos(x)) ? centavos(x) : centavos(x).toFixed(2)}`;

// El cliente hace su pedido. Todo pasa dentro de una transacción: si dos personas
// piden los últimos panes al mismo tiempo, solo una se los lleva.
exports.hacerPedido = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('hacerPedido', req);
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Inicia sesión para hacer tu pedido.');
  await revisarVersion(uid, req.data && req.data.app);
  const r = await crearPedido(uid, req.data || {});
  return { id: r.id, regalos: r.regalos, saldoUsado: r.saldoUsado };
});

// Para pedir hay que tener la app al día (ver version.js). Si no, se rechaza con
// details.actualizar = qué le falta, y la app enseña el botón para actualizar.
// El dueño lo puede apagar en Ajustes (config/app.forzarActualizar = false) si algo
// falla y los clientes no pueden actualizar. Al dueño nunca se le pide.
async function revisarVersion(uid, app) {
  const { android, web } = await versionesPublicadas();
  const falta = faltaActualizar(app, android, web);
  if (!falta) return;
  const config = (await getFirestore().collection('config').doc('app').get()).data() || {};
  if (config.forzarActualizar === false) return;
  if (await esDueno(uid)) return;
  logger.info('version vieja', { uid, falta, app: app || null });
  throw new HttpsError('failed-precondition', MENSAJES_VERSION[falta], { actualizar: falta });
}

// Hace el pedido de [uid] con los datos [d] (los mismos que manda la app a hacerPedido).
// Lo usan hacerPedido (el cliente pide) y responderDiaPedido (el dueño abre el día
// que el cliente pidió y su pedido se hace solo).
// opts.sugerencia = { ref, fecha }: viene de un día que pidió el cliente. Entonces:
//  - se usa todo el saldo a favor que alcance (el cliente no está viendo la pantalla);
//  - si ya tiene pedido para esa fecha no se hace otro: la sugerencia queda con ese;
//  - la sugerencia se marca hecha en la misma transacción, así aunque el dueño pique
//    dos veces no sale el pedido doble.
// Regresa { id, regalos, saldoUsado, resumen } o { yaTenia: true, id } o { yaRespondida: true }.
async function crearPedido(uid, d, opts = {}) {
  const sug = opts.sugerencia || null;
  // Cuenta bloqueada por el dueño o nueva sin correo confirmado: no pide (ver revisarCliente).
  await revisarCliente(uid);

  const date = d.deliveryDate;
  if (typeof date !== 'string' || !DIA_RE.test(date)) {
    throw new HttpsError('invalid-argument', 'Falta el día de entrega.');
  }
  if (!['transferencia', 'efectivo'].includes(d.paymentMethod)) {
    throw new HttpsError('invalid-argument', 'Forma de pago no válida.');
  }
  const pedidos = Array.isArray(d.items) ? d.items : [];
  const qtyById = {};
  // Sabores que eligió (donas: { Chocolate: 2, Caramelo: 1 }). Se revisan contra el catálogo abajo.
  const saboresById = {};
  for (const it of pedidos) {
    const qty = Number(it && it.qty);
    if (!it || typeof it.productId !== 'string' || !it.productId || !Number.isInteger(qty) || qty < 1 || qty > 500) {
      throw new HttpsError('invalid-argument', 'Revisa las cantidades de tu pedido.');
    }
    qtyById[it.productId] = (qtyById[it.productId] || 0) + qty;
    if (it.sabores && typeof it.sabores === 'object' && !Array.isArray(it.sabores)) {
      const elegidos = saboresById[it.productId] || (saboresById[it.productId] = {});
      const entradas = Object.entries(it.sabores);
      if (entradas.length > MAX_SABORES) throw new HttpsError('invalid-argument', 'Revisa los sabores de tu pedido.');
      for (const [sabor, n] of entradas) {
        const nombre = sabor.trim();
        if (!nombre || nombre.length > 40 || !Number.isInteger(n) || n < 0 || n > 500) {
          throw new HttpsError('invalid-argument', 'Revisa los sabores de tu pedido.');
        }
        if (n > 0) elegidos[nombre] = (elegidos[nombre] || 0) + n;
      }
    }
  }
  const ids = Object.keys(qtyById);
  if (ids.length === 0 || ids.length > 30) throw new HttpsError('invalid-argument', 'Tu carrito está vacío.');

  let proof = d.paymentProofPath;
  if (typeof proof !== 'string' || !proof.startsWith(`payment-proofs/${uid}/`)) proof = null;

  const db = getFirestore();
  const dayRef = db.collection('deliveryDays').doc(date);
  const stockRef = db.collection('dayStock').doc(date);
  const orderRef = db.collection('orders').doc();
  // Eligió "Entrega especial en Acuity" en vez de su dirección: tiene que ser un
  // lugar que el dueño deja elegir (si lo apagó mientras pedía, no se hace).
  const elegido = texto(d.puntoElegido, 80);
  const puntoElegido = elegido ? await puntoParaClientes(db, elegido) : null;
  if (elegido && !puntoElegido) {
    throw new HttpsError('failed-precondition',
      `Ya no tenemos entrega especial en ${elegido}. Elige otra opción en "Entregar en".`);
  }
  // El envío lo calcula el servidor (lo que mande el celular no cuenta).
  const config = (await db.collection('config').doc('app').get()).data() || {};
  const lat = numeroONull(d.lat);
  const lng = numeroONull(d.lng);
  const direccion = texto(d.address, 300);

  // Promociones (ver arriba). Lo que se puede revisar antes de la transacción.
  const reglas = reglasPromo(config);
  const regalo = (reglas.lealtad || reglas.bienvenida) ? await productoRegalo(db, reglas) : null;
  const domicilioUsado = reglas.bienvenida && regalo
    ? await domicilioYaRegalado(db, uid, lat, lng, direccion) : false;
  const promoRef = db.collection('promoClientes').doc(uid);
  const regalados = { lealtad: 0, bienvenida: 0 };
  // Saldo a favor que vio el cliente en su pantalla (lo que se le descuenta).
  // Las versiones viejas de la app no lo mandan: a ellas no se les descuenta y el
  // saldo se queda para cuando pidan con la app al día (así no pagan algo distinto
  // a lo que vieron).
  const saldoMostrado = typeof d.saldoMostrado === 'number' && Number.isFinite(d.saldoMostrado)
    ? centavos(d.saldoMostrado) : null;
  const saldoRef = db.collection('saldos').doc(uid);
  // Del día que pidió: se usa lo que alcance de su saldo, sin comparar con la pantalla.
  const usarSaldo = saldoMostrado !== null || !!sug;
  let saldoUsado = 0;
  // Lo que se le dice al cliente en el aviso (solo pedidos que vienen de un día que pidió).
  let resumen = null;
  let salida = null;

  await db.runTransaction(async (tx) => {
    salida = null;
    // Leer la ficha del cliente dentro de la transacción hace que dos pedidos suyos
    // al mismo tiempo vayan en fila (y no se lleven dos veces el mismo pan gratis).
    const misPedidos = await tx.get(db.collection('orders').where('customerId', '==', uid));
    if (sug) {
      const s = await tx.get(sug.ref);
      if (!s.exists || s.get('estado')) {
        salida = { yaRespondida: true };
        return;
      }
      // Ya pidió ese día por su cuenta (por ejemplo, con "Pedir esto"): no se hace otro.
      const ya = misPedidos.docs.find((o) => o.get('status') !== 'cancelado'
        && fechaDeReparto(o.get('deliveryDate')) === sug.fecha);
      if (ya) {
        tx.update(sug.ref, {
          estado: 'pedido', orderId: ya.id, notified: true, seen: true,
          respondidoEn: FieldValue.serverTimestamp(),
        });
        salida = { yaTenia: true, id: ya.id };
        return;
      }
    }
    const day = await tx.get(dayRef);
    if (!day.exists || day.get('open') !== true || day.get('closed') === true) {
      throw new HttpsError('failed-precondition', 'Ese día ya no recibe pedidos. Elige otro día.');
    }
    // Se puede pedir hasta que termina el día en México (00:00 UTC + 30 h).
    const [y, m, dd] = date.split('-').map(Number);
    if (Date.now() >= Date.UTC(y, m - 1, dd) + 30 * 3600 * 1000) {
      throw new HttpsError('failed-precondition', 'Ese día ya pasó. Elige otro día.');
    }
    const slots = day.get('slots') || [];
    if (!slots.includes(d.slot)) throw new HttpsError('failed-precondition', 'Ese horario ya no está disponible.');
    // Día especial: se entrega en el lugar, no en la dirección que mande el celular.
    // Si no, el lugar de entrega especial que eligió el cliente (o su dirección).
    const punto = puntoDelDia(day) || puntoElegido;

    const prods = await tx.getAll(...ids.map((id) => db.collection('products').doc(id)));
    const stock = await tx.get(stockRef);
    const promo = await tx.get(promoRef);
    const saldoDoc = usarSaldo ? await tx.get(saldoRef) : null;

    // Nombre y precio salen del catálogo, no del celular.
    const items = [];
    const need = {};
    const labels = {};
    for (const p of prods) {
      const pd = p.data();
      if (!p.exists || pd.available === false) {
        throw new HttpsError('failed-precondition',
          `${(pd && pd.name) || 'Un producto'} ya no está disponible. Quítalo de tu carrito.`);
      }
      const qty = qtyById[p.id];
      const item = { productId: p.id, name: pd.name || '', price: Number(pd.price) || 0, qty };
      const sabores = saboresDe(pd);
      if (sabores.length) item.sabores = saboresDelPedido(pd, sabores, saboresById[p.id] || {}, qty);
      items.push(item);
      const key = stockKey(p.id, pd);
      need[key] = (need[key] || 0) + qty;
      labels[key] = stockLabel(p.id, pd);
    }

    const limits = day.get('stock') || {};
    const used = { ...(stock.get('used') || {}) };
    for (const [key, qty] of Object.entries(need)) {
      const limit = limits[key];
      if (typeof limit === 'number') {
        const left = Math.max(0, limit - (used[key] || 0));
        if (qty > left) {
          throw new HttpsError('resource-exhausted', left === 0
            ? `Ya no quedan panes de ${labels[key]} para ese día. Prueba otro día.`
            : `Solo quedan ${left} de ${labels[key]} para ese día. Ajusta tu pedido.`);
        }
      }
      used[key] = (used[key] || 0) + qty;
    }

    // Piezas compradas: las que pagan (la tarjeta de lealtad y la bienvenida las usan).
    const pagadas = items.reduce((s, i) => s + i.qty, 0);
    // Para el envío solo cuentan algunos panes (normalmente chocolatín y croissants).
    const paraEnvio = piezasEnvio(config, items);
    const subtotal = items.reduce((s, i) => s + i.price * i.qty, 0);
    // Muy lejos o muy poquito para lo lejos que está (Ajustes → Envío). La app ya
    // se lo enseña antes de pedir; esto es por si trae una versión vieja.
    const fueraDeZona = punto ? null
      : faltaMapa(config, lat, lng)
        || limiteEnvio(config, lat, lng, paraEnvio, nombresQueNoCuentan(config, items));
    if (fueraDeZona) throw new HttpsError('failed-precondition', fueraDeZona);
    const shippingFee = punto ? 0 : costoEnvio(config, lat, lng, paraEnvio);
    // Lo que el cliente vio en su pantalla. Si no es lo mismo (por ejemplo, cambiaste
    // el precio por km mientras pedía), no se hace el pedido: la app le enseña el
    // envío nuevo y él decide. Así nunca se cobra algo distinto a lo que vio.
    // Las versiones viejas de la app no lo mandan y siguen igual que antes.
    const visto = d.envioMostrado;
    if (Number.isInteger(visto) && visto !== shippingFee) {
      throw new HttpsError('aborted',
        `El envío ahora es de $${shippingFee}, no de $${visto}. Revisa tu total.`,
        { envio: shippingFee });
    }

    // ----- Saldo a favor -----
    // Se descuenta todo lo que alcance; si sobra, se queda para el siguiente pedido.
    const saldoAntes = saldoDoc ? saldoDe(saldoDoc) : 0;
    saldoUsado = usarSaldo ? saldoAUsar(saldoAntes, subtotal + shippingFee) : 0;
    if (saldoMostrado !== null && Math.abs(saldoUsado - saldoMostrado) > 0.009) {
      // Cambió mientras pedía (por ejemplo, el dueño se lo acababa de poner o quitar).
      throw new HttpsError('aborted', 'Tu saldo a favor cambió. Revisa tu total y vuelve a intentar.',
        { saldo: saldoUsado });
    }
    // El saldo cubre todo: no hay nada que cobrar ni captura que subir.
    const pagadoConSaldo = saldoUsado > 0 && saldoUsado >= centavos(subtotal + shippingFee);

    // ----- Pan gratis -----
    if (regalo) {
      const activos = misPedidos.docs.filter((o) => o.get('status') !== 'cancelado');
      const quiere = { bienvenida: 0, lealtad: 0 };
      const yaTuvoBienvenida = promo.exists && promo.get('bienvenida.activa') === true;
      // Los pedidos de días especiales no cuentan como "ya pidió": la bienvenida
      // se queda para su primer pedido a domicilio. Y en día especial no se da.
      const aDomicilio = activos.filter((o) => !o.get('puntoEntrega'));
      if (reglas.bienvenida && !punto && aDomicilio.length === 0 && pagadas >= reglas.minimo
        && !yaTuvoBienvenida && !domicilioUsado) {
        quiere.bienvenida = 1;
      }
      if (reglas.lealtad) {
        // En orden: cada pedido suma sus piezas que cuentan y cada pan de lealtad
        // que se le dio resta una tarjeta llena, sin bajar de 0 (lo que se regaló
        // cuando contaba cualquier pan no se cobra). Igual que LoyaltyCard en Dart.
        const ms = (o) => { const t = o.get('createdAt'); return t && t.toMillis ? t.toMillis() : Infinity; };
        const conTarjeta = activos
          .filter((o) => typeof o.get('lealtadPiezas') === 'number') // los de antes de la promo no
          .sort((a, b) => ms(a) - ms(b));
        let saldo = 0;
        for (const o of conTarjeta) {
          const its = o.get('items') || [];
          let dados = 0;
          for (const it of its) if (it.regalo === 'lealtad') dados += Number(it.qty) || 0;
          saldo = Math.max(0, saldo + piezasLealtad(reglas, its) - dados * reglas.meta);
        }
        quiere.lealtad = Math.min(10, Math.floor((saldo + piezasLealtad(reglas, items)) / reglas.meta));
      }
      // El regalo también usa cupo. Si ya no cabe, no se pone: el de lealtad se
      // queda guardado para el siguiente pedido.
      const key = stockKey(regalo.id, regalo.data);
      const limit = limits[key];
      let cabe = typeof limit === 'number' ? Math.max(0, limit - (used[key] || 0)) : Infinity;
      for (const tipo of ['bienvenida', 'lealtad']) {
        const n = Math.min(quiere[tipo], cabe);
        if (n <= 0) continue;
        items.push({ productId: regalo.id, name: regalo.data.name || '', price: 0, qty: n, regalo: tipo });
        used[key] = (used[key] || 0) + n;
        cabe -= n;
        regalados[tipo] = n;
      }
    }
    const pieces = items.reduce((s, i) => s + i.qty, 0);

    tx.set(promoRef, {
      actualizado: FieldValue.serverTimestamp(),
      ...(regalados.bienvenida ? {
        bienvenida: {
          activa: true,
          orderId: orderRef.id,
          direccion: direccionLimpia(direccion),
          lat,
          lng,
          fecha: FieldValue.serverTimestamp(),
        },
      } : {}),
    }, { merge: true });

    if (saldoUsado > 0) {
      tx.set(saldoRef, saldoConMovimiento(saldoDoc, saldoAntes - saldoUsado,
        { tipo: 'usado', monto: -saldoUsado, orderId: orderRef.id, dia: date }));
    }
    tx.set(stockRef, { used, updatedAt: FieldValue.serverTimestamp() });
    tx.create(orderRef, {
      customerId: uid,
      customerName: texto(d.customerName, 120),
      phone: texto(d.phone, 40),
      address: punto ? `Entrega en ${punto.name}` : direccion,
      addressNotes: punto ? punto.notes : texto(d.addressNotes, 300),
      ...(punto ? { puntoEntrega: punto.name, llegadaAvisada: false } : {}),
      items,
      pieces,
      lealtadPiezas: pagadas,
      subtotal,
      shippingFee,
      total: subtotal + shippingFee,
      // Lo que se pagó con saldo a favor (el cliente paga total - saldoUsado).
      ...(saldoUsado > 0 ? { saldoUsado } : {}),
      ...(pagadoConSaldo ? { pagadoConSaldo: true } : {}),
      deliveryDate: date,
      slot: d.slot,
      slotMinutes: Number(day.get('slotMinutes')) || 60,
      paymentMethod: d.paymentMethod,
      paymentProofPath: pagadoConSaldo ? null : proof,
      paymentVerified: pagadoConSaldo,
      cashCollected: pagadoConSaldo,
      status: 'recibido',
      notes: texto(d.notes, 500),
      lat: punto ? punto.lat : lat,
      lng: punto ? punto.lng : lng,
      nearNotified: false,
      // Se hizo solo al abrir el día que pidió el cliente (responderDiaPedido).
      ...(sug ? { desdeSugerencia: true } : {}),
      createdAt: FieldValue.serverTimestamp(),
    });
    if (sug) {
      tx.update(sug.ref, {
        estado: 'pedido', orderId: orderRef.id, motivo: FieldValue.delete(), notified: true, seen: true,
        respondidoEn: FieldValue.serverTimestamp(),
      });
    }
    resumen = {
      items, subtotal, shippingFee, total: subtotal + shippingFee, saldoUsado, pagadoConSaldo,
      slot: d.slot, slotMinutes: Number(day.get('slotMinutes')) || 60, punto: punto ? punto.name : null,
    };
  });

  if (salida) return salida;
  return { id: orderRef.id, regalos: regalados, saldoUsado, resumen };
}

// Si se cancela el pedido que traía el pan de bienvenida, el cliente lo puede
// volver a usar en su siguiente pedido.
exports.liberarBienvenida = onDocumentUpdated('orders/{id}', async (event) => {
  const antes = event.data.before.data();
  const despues = event.data.after.data();
  if (antes.status === 'cancelado' || despues.status !== 'cancelado') return;
  if (!(antes.items || []).some((it) => it.regalo === 'bienvenida')) return;
  const ref = getFirestore().collection('promoClientes').doc(antes.customerId);
  await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    if (doc.exists && doc.get('bienvenida.orderId') === event.params.id) {
      tx.update(ref, { 'bienvenida.activa': false });
    }
  });
});

// Si se cancela un pedido que usó saldo a favor, el saldo regresa al cliente
// (también si se borra sin haberse entregado, ver limpiarPedidoBorrado).
// Lo que se devuelve sale de los movimientos del saldo, no de lo que diga el
// pedido: así no se devuelve dos veces ni más de lo que de verdad se usó.
async function devolverSaldo(orderId, uid, dia, nota) {
  if (typeof uid !== 'string' || !uid || uid.includes('/')) return 0;
  const db = getFirestore();
  const ref = db.collection('saldos').doc(uid);
  return db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const n = saldoPorDevolver(doc, orderId);
    if (n <= 0) return 0;
    tx.set(ref, saldoConMovimiento(doc, saldoDe(doc) + n, { tipo: 'devuelto', monto: n, orderId, dia, nota }));
    return n;
  });
}

exports.devolverSaldoCancelado = onDocumentUpdated('orders/{id}', async (event) => {
  const antes = event.data.before.data();
  const despues = event.data.after.data();
  if (antes.status === 'cancelado' || despues.status !== 'cancelado' || !(despues.saldoUsado > 0)) return;
  const n = await devolverSaldo(event.params.id, despues.customerId, despues.deliveryDate, 'Pedido cancelado');
  if (n > 0) {
    await event.data.after.ref.update({ saldoDevuelto: n }).catch((e) => logger.warn('marcar saldo devuelto', e));
  }
});

// El cliente cambia a qué dirección se entrega un pedido que todavía no sale
// (de sus direcciones guardadas). Se vuelve a calcular el envío con la nueva.
exports.cambiarDireccion = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('cambiarDireccion', req);
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Inicia sesión para cambiar tu pedido.');
  const d = req.data || {};
  if (typeof d.orderId !== 'string' || !d.orderId || d.orderId.includes('/')) {
    throw new HttpsError('invalid-argument', 'Falta el pedido.');
  }
  const lat = numeroONull(d.lat);
  const lng = numeroONull(d.lng);
  const direccion = texto(d.address, 300);
  if (!direccion || lat === null || lng === null) {
    throw new HttpsError('invalid-argument', 'Marca la dirección en el mapa.');
  }

  const db = getFirestore();
  const orderRef = db.collection('orders').doc(d.orderId);
  const config = (await db.collection('config').doc('app').get()).data() || {};
  const promoRef = db.collection('promoClientes').doc(uid);
  // Se revisa antes de la transacción (es una consulta de muchos documentos).
  const domicilioUsado = await domicilioYaRegalado(db, uid, lat, lng, direccion);
  let aviso = null;

  const shippingFee = await db.runTransaction(async (tx) => {
    const order = await tx.get(orderRef);
    if (!order.exists || order.get('customerId') !== uid) {
      throw new HttpsError('permission-denied', 'No encontramos ese pedido.');
    }
    const o = order.data();
    if (!['recibido', 'confirmado'].includes(o.status)) {
      throw new HttpsError('failed-precondition', 'Ese pedido ya salió o ya no está activo. Escríbenos por WhatsApp.');
    }
    const day = await tx.get(db.collection('deliveryDays').doc(o.deliveryDate));
    if (day.exists && day.get('closed') === true) {
      throw new HttpsError('failed-precondition', 'Ya salimos a repartir ese día. Escríbenos por WhatsApp.');
    }
    if (o.puntoEntrega || puntoDelDia(day)) {
      throw new HttpsError('failed-precondition',
        `Ese día la entrega es en ${o.puntoEntrega || 'un solo lugar'}, no a domicilio.`);
    }
    const [y, m, dd] = String(o.deliveryDate).split('-').map(Number);
    if (Date.now() >= Date.UTC(y, m - 1, dd) + 30 * 3600 * 1000) {
      throw new HttpsError('failed-precondition', 'Ese día ya pasó.');
    }

    // El pan de bienvenida es uno por domicilio: no se puede mover a uno que ya lo tuvo.
    const items = Array.isArray(o.items) ? o.items : [];
    const traeBienvenida = items.some((it) => it.regalo === 'bienvenida');
    if (traeBienvenida && domicilioUsado) {
      throw new HttpsError('failed-precondition',
        'Este pedido trae pan de bienvenida y esa dirección ya lo recibió. Elige otra o escríbenos.');
    }
    const promo = traeBienvenida ? await tx.get(promoRef) : null;
    // Si el pedido usó saldo a favor, se vuelve a acomodar con el envío nuevo.
    const conSaldo = Number(o.saldoUsado) > 0;
    const saldoRef = db.collection('saldos').doc(uid);
    const saldoDoc = conSaldo ? await tx.get(saldoRef) : null;

    // Para el envío solo cuentan algunos panes (igual que al pedir).
    const paraEnvio = piezasEnvio(config, items);
    const subtotal = items.reduce((s, it) => s + (Number(it.price) || 0) * (Number(it.qty) || 0), 0);
    // La nueva dirección también tiene que quedar dentro de la zona de reparto.
    const fueraDeZona = limiteEnvio(config, lat, lng, paraEnvio, nombresQueNoCuentan(config, items));
    if (fueraDeZona) throw new HttpsError('failed-precondition', fueraDeZona);
    const fee = costoEnvio(config, lat, lng, paraEnvio);

    if (promo && promo.exists && promo.get('bienvenida.orderId') === orderRef.id) {
      // La nueva dirección también queda como "ya recibió bienvenida".
      tx.update(promoRef, {
        'bienvenida.otras': FieldValue.arrayUnion({ direccion: direccionLimpia(direccion), lat, lng }),
      });
    }
    // Saldo a favor: si el envío bajó y sobra saldo, regresa; si subió, se usa más
    // (lo que alcance). Si ya no lo cubre todo, el pedido vuelve a quedar por cobrar.
    const cambiosSaldo = {};
    if (conSaldo) {
      const disponible = saldoDe(saldoDoc);
      const usadoAntes = saldoPorDevolver(saldoDoc, orderRef.id);
      const usadoNuevo = saldoAUsar(disponible + usadoAntes, subtotal + fee);
      const extra = centavos(usadoNuevo - usadoAntes);
      if (extra !== 0) {
        tx.set(saldoRef, saldoConMovimiento(saldoDoc, disponible - extra, {
          tipo: extra > 0 ? 'usado' : 'devuelto',
          monto: -extra,
          orderId: orderRef.id,
          dia: o.deliveryDate,
          nota: 'Cambió la dirección',
        }));
      }
      const cubre = usadoNuevo > 0 && usadoNuevo >= centavos(subtotal + fee);
      cambiosSaldo.saldoUsado = usadoNuevo;
      if (o.pagadoConSaldo === true && !cubre) {
        Object.assign(cambiosSaldo, { pagadoConSaldo: false, paymentVerified: false, cashCollected: false });
      } else if (o.pagadoConSaldo !== true && cubre) {
        Object.assign(cambiosSaldo, { pagadoConSaldo: true, paymentVerified: true, cashCollected: true });
      }
    }
    tx.update(orderRef, {
      ...cambiosSaldo,
      address: direccion,
      addressNotes: texto(d.addressNotes, 300),
      lat,
      lng,
      shippingFee: fee,
      total: subtotal + fee,
      nearNotified: false,
      addressChangedAt: FieldValue.serverTimestamp(),
    });
    const antes = Number(o.shippingFee) || 0;
    aviso = {
      title: `📍 ${o.customerName || 'Un cliente'} cambió la dirección`,
      body: `Pedido del ${String(o.deliveryDate).slice(0, 10)} a las ${o.slot}: ${direccion}`
        + (fee !== antes ? ` · envío $${antes} → $${fee}` : ''),
    };
    return fee;
  });

  if (aviso) {
    await avisarDueno(aviso.title, aviso.body).catch((e) => logger.warn('aviso cambio de direccion', e));
  }
  return { shippingFee };
});

// Vuelve a contar los panes apartados de un día a partir de sus pedidos
// (los cancelados no cuentan). Se puede correr las veces que sea: siempre da lo mismo.
async function recontarDia(date) {
  if (!date) return;
  const db = getFirestore();
  const prods = await db.collection('products').get();
  const byId = Object.fromEntries(prods.docs.map((p) => [p.id, p.data()]));
  const stockRef = db.collection('dayStock').doc(date);
  await db.runTransaction(async (tx) => {
    await tx.get(stockRef); // para que un pedido al mismo tiempo no se pierda
    const orders = await tx.get(db.collection('orders').where('deliveryDate', '==', date));
    const used = {};
    for (const o of orders.docs) {
      if (o.get('status') === 'cancelado') continue;
      for (const it of o.get('items') || []) {
        const key = stockKey(it.productId, byId[it.productId]);
        used[key] = (used[key] || 0) + (Number(it.qty) || 0);
      }
    }
    tx.set(stockRef, { used, updatedAt: FieldValue.serverTimestamp() });
  });
}

// Lo que importa para el cupo de un pedido: día, si está cancelado y qué lleva.
const huellaCupo = (o) => (o ? JSON.stringify([o.deliveryDate, o.status === 'cancelado', o.items]) : '');

exports.recontarCupoPorPedido = onDocumentWritten('orders/{id}', async (event) => {
  const before = event.data && event.data.before.exists ? event.data.before.data() : null;
  const after = event.data && event.data.after.exists ? event.data.after.data() : null;
  if (huellaCupo(before) === huellaCupo(after)) return;
  const dates = new Set([before && before.deliveryDate, after && after.deliveryDate].filter(Boolean));
  for (const date of dates) await recontarDia(date);
});

// Al poner o cambiar el cupo de un día, se cuentan los pedidos que ya tenía.
exports.recontarCupoPorDia = onDocumentWritten('deliveryDays/{date}', async (event) => {
  if (!event.data || !event.data.after.exists) return;
  const before = event.data.before.exists ? event.data.before.get('stock') : undefined;
  const after = event.data.after.get('stock');
  if (event.data.before.exists && JSON.stringify(before) === JSON.stringify(after)) return;
  await recontarDia(event.params.date);
});

// Si el dueño junta o separa productos en grupos de masa, se recuentan los días que vienen.
exports.recontarCupoPorProducto = onDocumentWritten('products/{id}', async (event) => {
  const before = event.data && event.data.before.exists ? event.data.before.get('stockGroup') || '' : null;
  const after = event.data && event.data.after.exists ? event.data.after.get('stockGroup') || '' : null;
  if (before === after) return;
  const hoy = new Date(Date.now() - 6 * 3600 * 1000).toISOString().slice(0, 10); // hora de México
  const db = getFirestore();
  const dias = await db.collection('deliveryDays').where('__name__', '>=', hoy).get();
  for (const dia of dias.docs) await recontarDia(dia.id);
});

// Al borrar un pedido, también se borra la captura de la transferencia. Y si usó
// saldo a favor y no se entregó, el saldo regresa al cliente.
exports.limpiarPedidoBorrado = onDocumentDeleted('orders/{id}', async (event) => {
  const o = event.data && event.data.data();
  if (!o) return;
  if (o.saldoUsado > 0 && o.status !== 'entregado') {
    await devolverSaldo(event.params.id, o.customerId, o.deliveryDate, 'Pedido borrado')
      .catch((e) => logger.warn('devolver saldo de pedido borrado', e));
  }
  const path = o.paymentProofPath;
  if (typeof path !== 'string' || !path.startsWith('payment-proofs/')) return;
  await getStorage().bucket().file(path).delete({ ignoreNotFound: true });
});

// ---------------------------------------------------------------------------
// Mover o editar un día de entrega (solo el dueño)
// ---------------------------------------------------------------------------
// Cambia la fecha y/o el horario de un día. Sus pedidos pendientes se pasan al
// día nuevo (con su cupo) y a cada cliente le llega un aviso. Los entregados y
// cancelados se quedan donde estaban.
const HORA_RE = /^\d{2}:\d{2}$/;

async function esDueno(uid) {
  if (!uid) return false;
  const u = await getFirestore().collection('users').doc(uid).get();
  return u.get('role') === 'dueno';
}

// Horario nuevo de un pedido. Si se recorrió todo el horario (misma cantidad de
// horarios), cada pedido se recorre igual; si no, se queda en su hora o en la más cercana.
function horarioNuevo(slot, antes, despues) {
  const i = antes.indexOf(slot);
  if (antes.length === despues.length && i >= 0) return despues[i];
  if (despues.includes(slot)) return slot;
  const min = (s) => { const [h, m] = String(s).split(':').map(Number); return h * 60 + (m || 0); };
  return despues.reduce((best, s) => (Math.abs(min(s) - min(slot)) < Math.abs(min(best) - min(slot)) ? s : best));
}

function diaBonito(date) {
  const [y, m, d] = date.split('-').map(Number);
  return new Intl.DateTimeFormat('es-MX', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' })
    .format(new Date(Date.UTC(y, m - 1, d)));
}

function horarioBonito(slot, minutos) {
  const [h, m] = slot.split(':').map(Number);
  const ini = h * 60 + m;
  const fin = ini + (minutos || 60);
  const f = (x) => `${Math.floor(x / 60)}:${String(x % 60).padStart(2, '0')}`;
  return `${f(ini)} a ${f(fin)}`;
}

const PENDIENTES = ['recibido', 'confirmado', 'enCamino'];

exports.moverDia = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('moverDia', req);
  if (!(await esDueno(req.auth && req.auth.uid))) {
    throw new HttpsError('permission-denied', 'Solo el dueño puede mover días.');
  }
  const { from, to } = req.data || {};
  const slots = Array.isArray(req.data && req.data.slots) ? req.data.slots : [];
  const slotMinutes = Number((req.data && req.data.slotMinutes) || 60);
  if (![15, 30, 60].includes(slotMinutes)) {
    throw new HttpsError('invalid-argument', 'Cada horario dura 15, 30 o 60 minutos.');
  }
  if (!DIA_RE.test(String(from)) || !DIA_RE.test(String(to))) {
    throw new HttpsError('invalid-argument', 'Fecha no válida.');
  }
  // De 5:00 a 22:00 en cuartos de hora caben hasta 68 horarios.
  if (slots.length === 0 || slots.length > 96 || !slots.every((s) => HORA_RE.test(String(s)))) {
    throw new HttpsError('invalid-argument', 'Elige el horario del día.');
  }
  slots.sort();

  const db = getFirestore();
  const fromRef = db.collection('deliveryDays').doc(from);
  const toRef = db.collection('deliveryDays').doc(to);
  const avisos = [];

  await db.runTransaction(async (tx) => {
    avisos.length = 0;
    const dia = await tx.get(fromRef);
    if (!dia.exists) throw new HttpsError('not-found', 'Ese día ya no existe.');
    const pedidos = await tx.get(db.collection('orders').where('deliveryDate', '==', from));
    if (from !== to) {
      // Nunca se encima a otro reparto: la app escoge un id libre (fecha-2…).
      // Si aquí ya hay uno, la lista del celular venía vieja.
      if ((await tx.get(toRef)).exists) {
        throw new HttpsError('already-exists',
          `El ${diaBonito(to)} ya tiene ese reparto. Cierra esta ventana y vuelve a intentarlo.`);
      }
      const ocupado = await tx.get(db.collection('orders').where('deliveryDate', '==', to));
      if (ocupado.docs.some((o) => PENDIENTES.includes(o.get('status')))) {
        throw new HttpsError('failed-precondition',
          `El ${diaBonito(to)} ya tiene pedidos. Elige otra fecha.`);
      }
    }

    const antes = dia.get('slots') || [];
    const minutosAntes = Number(dia.get('slotMinutes')) || 60;
    const nuevo = { ...dia.data(), slots, slotMinutes };
    if (from !== to) {
      tx.set(toRef, nuevo);
      tx.delete(fromRef);
    } else {
      tx.update(fromRef, { slots, slotMinutes });
    }

    for (const o of pedidos.docs) {
      // Lo ya entregado (o cancelado) ya pasó: se queda en su fecha y su hora.
      // Si el día se va, esos pedidos se van solos al Historial.
      if (!PENDIENTES.includes(o.get('status'))) continue;
      const slot = horarioNuevo(o.get('slot'), antes, slots);
      if (from === to && slot === o.get('slot') && minutosAntes === slotMinutes) continue;
      if (from === to && slot === o.get('slot')) {
        // Mismo horario de inicio, solo cambió cuánto dura: no hace falta avisar.
        tx.update(o.ref, { slotMinutes });
        continue;
      }
      tx.update(o.ref, {
        deliveryDate: to,
        slot,
        slotMinutes,
        // Lo que ve el cliente en su pedido: "Tu entrega se movió".
        movedFrom: { date: from, slot: o.get('slot'), slotMinutes: minutosAntes },
        movedAt: FieldValue.serverTimestamp(),
      });
      avisos.push({ uid: o.get('customerId'), slot });
    }
  });

  // El cupo del día viejo y del nuevo se recuentan solos al moverse los pedidos.
  for (const a of avisos) {
    try {
      await avisarCliente(a.uid, 'Cambiamos tu entrega 🗓️',
        `Tu pedido ahora llega el ${diaBonito(to)}, de ${horarioBonito(a.slot, slotMinutes)}. ¡Gracias por tu paciencia!`);
    } catch (e) {
      console.error('No se pudo avisar a', a.uid, e);
    }
  }
  return { moved: avisos.length };
});

// ---------------------------------------------------------------------------
// Correo bonito para recuperar la contraseña
// ---------------------------------------------------------------------------
// Se manda desde el Gmail de la panadería con el diseño de functions/correo.js.
// El Gmail y su "contraseña de aplicación" se guardan como secretos:
//   firebase functions:secrets:set CORREO_GMAIL
//   firebase functions:secrets:set CLAVE_GMAIL
// Si algo falla, la app manda el correo normal de Firebase (en español).
const { defineSecret } = require('firebase-functions/params');
const { getAuth } = require('firebase-admin/auth');
const nodemailer = require('nodemailer');
const crypto = require('node:crypto');
const path = require('node:path');
const { correoRecuperacion, correoVerificacion } = require('./correo');

const correoGmail = defineSecret('CORREO_GMAIL');
const claveGmail = defineSecret('CLAVE_GMAIL');

// Para que nadie use esto para llenar de correos a alguien (y Gmail no bloquee la cuenta).
const MAX_POR_CORREO_POR_HORA = 3;
const MAX_POR_DIA = 300; // Gmail gratis permite unos 500 al día.

exports.mandarRecuperacion = onCall({ secrets: [correoGmail, claveGmail], enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('mandarRecuperacion', req);
  const email = String((req.data && req.data.email) || '').trim().toLowerCase();
  if (email.length > 200 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new HttpsError('invalid-argument', 'El correo no es válido.');
  }

  // Si no hay cuenta con ese correo no se manda nada, y no se dice, para no revelar quién tiene cuenta.
  let usuario;
  try {
    usuario = await getAuth().getUserByEmail(email);
  } catch (e) {
    if (e.code === 'auth/user-not-found') return { ok: true };
    console.error('No se pudo buscar la cuenta', e);
    throw new HttpsError('internal', 'No se pudo buscar la cuenta.');
  }

  const db = getFirestore();
  const refCorreo = db.collection('limitesCorreo')
    .doc(crypto.createHash('sha256').update(email).digest('hex'));
  const refDia = db.collection('limitesCorreo').doc(`dia-${new Date().toISOString().slice(0, 10)}`);
  const permiso = await db.runTransaction(async (tx) => {
    const [porCorreo, porDia] = await tx.getAll(refCorreo, refDia);
    const ahora = Date.now();
    const recientes = (porCorreo.get('envios') || []).filter((t) => ahora - t < 3600 * 1000);
    if (recientes.length >= MAX_POR_CORREO_POR_HORA) return 'ya-se-mando';
    if ((porDia.get('total') || 0) >= MAX_POR_DIA) return 'limite-del-dia';
    tx.set(refCorreo, { envios: [...recientes, ahora] });
    tx.set(refDia, { total: FieldValue.increment(1) }, { merge: true });
    return 'ok';
  });
  // Ya se le mandaron varios en la última hora: no se manda otro, pero tampoco se dice nada.
  if (permiso === 'ya-se-mando') return { ok: true };
  // Muchos en el día: que la app mande el correo normal de Firebase.
  if (permiso === 'limite-del-dia') throw new HttpsError('resource-exhausted', 'Muchos correos hoy.');

  let enlace;
  try {
    enlace = new URL(await getAuth().generatePasswordResetLink(email));
  } catch (e) {
    console.error('No se pudo crear el enlace', e);
    throw new HttpsError('internal', 'No se pudo crear el enlace.');
  }
  enlace.searchParams.set('lang', 'es'); // la página para poner la contraseña, en español

  // Saludo con su nombre, si lo tiene en su perfil.
  let nombre = '';
  try {
    const perfil = await db.collection('users').doc(usuario.uid).get();
    nombre = String(perfil.get('name') || '').trim().split(/\s+/)[0].slice(0, 40);
  } catch (_) { /* sin nombre */ }

  const { subject, html, text } = correoRecuperacion({ nombre, enlace: enlace.toString() });
  const prueba = process.env.FUNCTIONS_EMULATOR === 'true';
  const remitente = (correoGmail.value() || '').trim() || 'panaderoso@example.com';
  const transporte = prueba
    ? nodemailer.createTransport({ jsonTransport: true })
    : nodemailer.createTransport({
      service: 'gmail',
      auth: { user: remitente, pass: (claveGmail.value() || '').replace(/\s/g, '') },
      connectionTimeout: 10000,
      greetingTimeout: 10000,
      socketTimeout: 20000,
    });
  try {
    const info = await transporte.sendMail({
      from: { name: 'Panaderoso', address: remitente },
      to: email,
      subject,
      html,
      text,
      attachments: [{ filename: 'oso.png', path: path.join(__dirname, 'imagenes', 'oso.png'), cid: 'oso' }],
    });
    if (prueba) console.log('CORREO_DE_PRUEBA', info.message);
  } catch (e) {
    console.error('No se pudo mandar el correo con Gmail', e);
    throw new HttpsError('unavailable', 'No se pudo mandar el correo.');
  }
  return { ok: true };
});

// ---------------------------------------------------------------------------
// Mensaje escrito por el dueño ("No te preocupes, ya voy en camino")
// ---------------------------------------------------------------------------
// El dueño escribe un mensaje en la app y le llega como notificación a:
//   - todos los clientes con pedido pendiente en un día ({ dia: '2026-11-23' }), o
//   - los clientes que él eligió ({ clientes: ['uid1', 'uid2'] }).
// Solo el dueño puede mandarlos. Regresa a cuántos les llegó y cuántos no tienen
// los avisos activados (para que les mande WhatsApp si hace falta).
const MAX_LETRAS_MENSAJE = 300;
const MAX_CLIENTES_MENSAJE = 200;

exports.mandarMensaje = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('mandarMensaje', req);
  if (!(await esDueno(req.auth && req.auth.uid))) {
    throw new HttpsError('permission-denied', 'Solo el dueño puede mandar mensajes.');
  }
  const datos = req.data || {};
  const texto = String(datos.mensaje || '').trim();
  if (!texto) throw new HttpsError('invalid-argument', 'Escribe el mensaje.');
  if (texto.length > MAX_LETRAS_MENSAJE) {
    throw new HttpsError('invalid-argument', `El mensaje es muy largo (máximo ${MAX_LETRAS_MENSAJE} letras).`);
  }

  const db = getFirestore();
  let clientes;
  if (datos.dia !== undefined && datos.dia !== null) {
    if (!DIA_RE.test(String(datos.dia))) throw new HttpsError('invalid-argument', 'Fecha no válida.');
    const pedidos = await db.collection('orders')
      .where('deliveryDate', '==', String(datos.dia))
      .where('status', 'in', PENDIENTES)
      .get();
    clientes = pedidos.docs.map((d) => d.get('customerId'));
  } else if (Array.isArray(datos.clientes)) {
    clientes = datos.clientes;
  } else {
    throw new HttpsError('invalid-argument', 'Elige a quién mandarle el mensaje.');
  }
  clientes = [...new Set(clientes.filter((u) => typeof u === 'string' && u && !u.includes('/')))];
  if (clientes.length === 0) throw new HttpsError('failed-precondition', 'No hay clientes a quién mandarle.');
  if (clientes.length > MAX_CLIENTES_MENSAJE) {
    throw new HttpsError('invalid-argument', `Son muchos clientes (máximo ${MAX_CLIENTES_MENSAJE}).`);
  }

  const resultados = await Promise.all(clientes.map((uid) =>
    avisarCliente(uid, 'Panaderoso 🥐', texto).catch((e) => {
      logger.warn('mensaje', uid, e);
      return false;
    })));
  const enviados = resultados.filter(Boolean).length;
  logger.info('mensaje del dueño', { clientes: clientes.length, enviados });
  return { enviados, sinAvisos: clientes.length - enviados };
});

// ---------------------------------------------------------------------------
// Días que piden los clientes → su pedido se hace solo
// ---------------------------------------------------------------------------
// El cliente pide un día que no está abierto y deja todo listo en
// dayRequests/{uid_fecha}.pedido: el pan (con sabores), a dónde y cómo paga.
// El dueño contesta una sola vez por día:
//  - "si" (ya abrió ese día): a cada uno se le hace su pedido con la misma cuenta de
//    hacerPedido (cupo, envío, zona de reparto, promos, saldo a favor) y le llega el
//    aviso "Tu pedido ya quedó". Si algo no deja (ya no alcanzó el pan, quedó fuera
//    de zona...), queda estado 'fallo' con el motivo y le llega un aviso para que lo
//    pida él con "Pedir esto". Las sugerencias de versiones viejas de la app (sin
//    .pedido) reciben el aviso de antes: "Abrimos el día que pediste, ya puedes pedir".
//  - "no": estado 'rechazada' y le llega un aviso muy claro de que ese día no habrá
//    pan (en la app además le sale una tarjeta hasta que la quita).
// estado, orderId, motivo y respondidoEn solo los escribe el servidor (firestore.rules).

// Franjas de hora que puede pedir el cliente (minutos del día). Igual que requestBands
// en lib/logic/day_requests.dart.
const FRANJAS = {
  temprano: [6 * 60, 9 * 60],
  manana: [9 * 60, 12 * 60],
  mediodia: [12 * 60, 15 * 60],
  tarde: [15 * 60, 18 * 60],
  noche: [18 * 60, 21 * 60],
};
const minutoDe = (s) => { const [h, m] = String(s).split(':').map(Number); return h * 60 + (m || 0); };
// 'AAAA-MM-DD-2' (segundo reparto) → 'AAAA-MM-DD'.
const fechaDeReparto = (id) => String(id || '').slice(0, 10);
const enFranja = (slot, franja) => { const m = minutoDe(slot); return m >= franja[0] && m < franja[1]; };

// Qué reparto de esa fecha le toca: solo de su mismo lugar (a domicilio o el punto
// que pidió); el que tenga horario en su franja y, si ninguno, el primero.
// Igual que dayForRequest en Dart, pero sin cambiarle el lugar.
// Con [sePuedeElegir] (pidió en un lugar que el cliente elige cualquier día, como
// Acuity) y sin reparto especial ahí, le toca el de a domicilio con entrega especial.
function repartoParaSugerencia(sug, repartos, sePuedeElegir = false) {
  const lugar = sinAcentos(texto(sug.place, 80));
  let mismos = repartos.filter((r) => {
    const punto = puntoDelDia(r);
    return lugar ? !!punto && sinAcentos(punto.name) === lugar : !punto;
  });
  if (!mismos.length && lugar && sePuedeElegir) mismos = repartos.filter((r) => !puntoDelDia(r));
  const franja = FRANJAS[sug.band];
  return mismos.find((r) => franja && (r.get('slots') || []).some((s) => enFranja(s, franja)))
    || mismos[0] || null;
}

// El primer horario que empieza dentro de su franja; si ninguno, el más cercano.
function horarioParaSugerencia(sug, reparto) {
  const slots = (reparto.get('slots') || []).filter((s) => HORA_RE.test(s)).sort();
  if (!slots.length) return null;
  const franja = FRANJAS[sug.band];
  if (!franja) return slots[0];
  const dentro = slots.find((s) => enFranja(s, franja));
  if (dentro) return dentro;
  const lejos = (s) => (minutoDe(s) < franja[0] ? franja[0] - minutoDe(s) : minutoDe(s) - franja[1] + 1);
  return slots.reduce((a, b) => (lejos(b) < lejos(a) ? b : a));
}

// "4 Chocolatín, 2 Donas. Entrega de 9:00 a 10:00. Total $130 en efectivo al recibir."
function textoPedidoHecho(r, metodo) {
  const pan = r.items.filter((i) => !i.regalo).map((i) => `${i.qty} ${i.name}`).join(', ');
  const regalo = r.items.filter((i) => i.regalo).reduce((s, i) => s + i.qty, 0);
  const cuando = `${r.punto ? `En ${r.punto}` : 'Entrega'} de ${horarioBonito(r.slot, r.slotMinutes)}`;
  const aPagar = centavos(r.total - r.saldoUsado);
  const pago = r.pagadoConSaldo ? 'Lo paga tu saldo a favor.'
    : metodo === 'transferencia' ? `Total ${pesos(aPagar)} por transferencia (tu captura la subes en Mis pedidos).`
      : `Total ${pesos(aPagar)} en efectivo al recibir.`;
  return [`${pan}.`, `${cuando}.`, pago, regalo ? `¡Lleva ${regalo} de regalo! 🎁` : ''].filter(Boolean).join(' ');
}

// Marca la sugerencia (si nadie la contestó todavía). Regresa true si la marcó.
async function contestarSugerencia(ref, cambios) {
  return getFirestore().runTransaction(async (tx) => {
    const s = await tx.get(ref);
    if (!s.exists || s.get('estado')) return false;
    tx.update(ref, { ...cambios, notified: true, seen: true, respondidoEn: FieldValue.serverTimestamp() });
    return true;
  });
}

const avisarSinTronar = (uid, title, body, extra) =>
  avisarCliente(uid, title, body, extra).catch((e) => {
    logger.warn('aviso de día pedido', uid, e);
    return false;
  });

exports.responderDiaPedido = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('responderDiaPedido', req);
  if (!(await esDueno(req.auth && req.auth.uid))) {
    throw new HttpsError('permission-denied', 'Solo el dueño puede contestar los días que piden.');
  }
  const datos = req.data || {};
  const fecha = String(datos.fecha || '');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fecha)) throw new HttpsError('invalid-argument', 'Fecha no válida.');
  if (!['si', 'no'].includes(datos.respuesta)) throw new HttpsError('invalid-argument', 'Respuesta no válida.');

  const db = getFirestore();
  const dia = diaBonito(fecha).replace(',', ''); // "sábado 12 de diciembre"
  const tag = `dia-pedido-${fecha}`;
  // Las que siguen esperando respuesta, la más vieja primero (quien pidió primero
  // alcanza pan primero si el cupo no da para todos).
  const ms = (doc) => { const t = doc.get('createdAt'); return t && t.toMillis ? t.toMillis() : Infinity; };
  const esperando = (await db.collection('dayRequests').where('date', '==', fecha).get()).docs
    .filter((doc) => !doc.get('estado'))
    .sort((a, b) => ms(a) - ms(b));
  const nombre = (doc) => texto(doc.get('customerName'), 120) || 'Cliente';

  if (datos.respuesta === 'no') {
    const res = { rechazadas: [], sinAvisos: 0 };
    for (const doc of esperando) {
      if (!(await contestarSugerencia(doc.ref, { estado: 'rechazada' }))) continue;
      res.rechazadas.push(nombre(doc));
      const llego = await avisarSinTronar(doc.get('customerId'), `😔 El ${dia} no habrá pan`,
        'No vamos a poder abrir ese día, así que tu pedido NO se hizo y no tienes que pagar nada. '
        + 'Si quieres, pide para otro día en la app 🐻', { tag });
      if (!llego) res.sinAvisos++;
    }
    logger.info('día pedido: no', { fecha, clientes: res.rechazadas.length });
    return res;
  }

  // "Sí": los repartos de esa fecha que todavía reciben pedidos.
  const numero = (id) => Number(id.slice(11)) || 1;
  const repartos = (await db.collection('deliveryDays')
    .where(FieldPath.documentId(), '>=', fecha)
    .where(FieldPath.documentId(), '<=', `${fecha}-99`)
    .get()).docs
    .filter((r) => fechaDeReparto(r.id) === fecha && r.get('open') === true && r.get('closed') !== true)
    .sort((a, b) => numero(a.id) - numero(b.id));
  if (!repartos.length) {
    throw new HttpsError('failed-precondition', `Primero abre el ${dia} en Días de entrega.`);
  }

  const res = { hechos: [], fallos: [], avisados: [], yaTenian: [], sinAvisos: 0 };
  // Lugar pedido → el lugar guardado que los clientes pueden elegir (o null).
  const puntosCliente = new Map();
  for (const doc of esperando) {
    const s = doc.data();
    const uid = s.customerId;
    const p = s.pedido;
    if (!p || typeof p !== 'object' || !Array.isArray(p.items) || p.items.length === 0) {
      // Versión vieja de la app: solo dijo día y hora. Se le avisa para que pida él.
      if (s.notified === true) continue;
      await doc.ref.update({ notified: true, seen: true });
      res.avisados.push(nombre(doc));
      const llego = await avisarSinTronar(uid, 'Panaderoso 🥐',
        `¡Abrimos el ${dia} como lo pediste! 🥐 Ya puedes hacer tu pedido en la app.`);
      if (!llego) res.sinAvisos++;
      continue;
    }

    let motivo = null;
    let r = null;
    // A una cuenta que bloqueaste no se le hace el pedido ni se le avisa nada.
    let bloqueado = false;
    // Pidió en un lugar (Acuity): ¿el cliente lo puede elegir cualquier día?
    const lugar = texto(s.place, 80);
    if (lugar && !puntosCliente.has(lugar)) puntosCliente.set(lugar, await puntoParaClientes(db, lugar));
    const puntoCliente = lugar ? puntosCliente.get(lugar) : null;
    const reparto = repartoParaSugerencia(s, repartos, !!puntoCliente);
    if (!reparto) {
      const otro = puntoDelDia(repartos[0]);
      motivo = otro ? `Ese día la entrega es en ${otro.name}, no ${s.place ? `en ${s.place}` : 'a domicilio'}.`
        : `Ese día la entrega es a domicilio, no en ${s.place}.`;
    } else {
      const u = await db.collection('users').doc(uid).get();
      try {
        r = await crearPedido(uid, {
          deliveryDate: reparto.id,
          slot: horarioParaSugerencia(s, reparto),
          paymentMethod: p.paymentMethod,
          items: p.items,
          customerName: (u.exists && u.get('name')) || s.customerName,
          phone: (u.exists && u.get('phone')) || '',
          address: p.address,
          addressNotes: p.addressNotes,
          lat: p.lat,
          lng: p.lng,
          notes: s.note,
          // Día a domicilio y pidió en Acuity: entrega especial ahí.
          ...(puntoCliente && !puntoDelDia(reparto) ? { puntoElegido: puntoCliente.name } : {}),
        }, { sugerencia: { ref: doc.ref, fecha } });
      } catch (e) {
        if (!(e instanceof HttpsError)) logger.error('pedido de día pedido', uid, e);
        motivo = e instanceof HttpsError ? e.message : 'Algo falló al hacer tu pedido.';
        bloqueado = !!(e instanceof HttpsError && e.details && e.details.bloqueado);
        if (bloqueado) motivo = 'Está bloqueado.';
      }
    }
    if (r && r.yaRespondida) continue;
    if (r && r.yaTenia) {
      res.yaTenian.push(nombre(doc));
      continue;
    }
    let llego;
    if (r) {
      res.hechos.push(nombre(doc));
      llego = await avisarSinTronar(uid, `✅ ¡Abrimos el ${dia}! Tu pedido ya quedó`,
        textoPedidoHecho(r.resumen, p.paymentMethod), { tag });
    } else {
      if (!(await contestarSugerencia(doc.ref, { estado: 'fallo', motivo: texto(motivo, 300) }))) continue;
      res.fallos.push({ nombre: nombre(doc), motivo });
      if (bloqueado) continue;
      llego = await avisarSinTronar(uid, `Abrimos el ${dia}, pero tu pedido no se pudo hacer`,
        `${motivo} Entra a la app para pedirlo tú 🐻`, { tag });
    }
    if (!llego) res.sinAvisos++;
  }
  logger.info('día pedido: sí', {
    fecha, hechos: res.hechos.length, fallos: res.fallos.length, avisados: res.avisados.length,
  });
  return res;
});

// ---------------------------------------------------------------------------
// Chat directo cliente ↔ dueño
// ---------------------------------------------------------------------------
// Cada cliente tiene una conversación: chats/{uid del cliente}, con sus mensajes en
// chats/{uid}/messages. La app escribe el mensaje directo (así sale luego luego y,
// sin señal, se sube después); las reglas revisan quién escribe (firestore.rules).
// Aquí, al llegar cada mensaje: se pone al día el resumen de la conversación
// (último mensaje, cuántos sin leer, nombre y teléfono del cliente) y se avisa al otro.
// Nada se borra: queda todo el historial (solo se borra si el cliente borra su cuenta).
const MAX_RESUMEN_CHAT = 200;

exports.avisoMensajeChat = onDocumentCreated('chats/{uid}/messages/{id}', async (event) => {
  const m = event.data?.data();
  if (!m) return;
  const { uid, id } = event.params;
  const delDueno = m.from === 'dueno';
  const texto = String(m.text || '').trim();
  if (!texto) return;
  const db = getFirestore();
  const chatRef = db.collection('chats').doc(uid);
  const usuario = await db.collection('users').doc(uid).get();
  const nombre = String(usuario.get('name') || '').trim() || 'Cliente';
  const at = m.at || FieldValue.serverTimestamp();

  // En una transacción, para que dos mensajes seguidos no se pisen el "último mensaje"
  // y para no contar dos veces el mismo si esta función corre de nuevo.
  const nuevo = await db.runTransaction(async (tx) => {
    const chat = await tx.get(chatRef);
    if ((chat.get('contados') || []).includes(id)) return false;
    const antes = chat.get('lastAt');
    const esElUltimo = !antes || !m.at || antes.toMillis() <= m.at.toMillis();
    const cambios = {
      customerId: uid,
      customerName: nombre,
      phone: String(usuario.get('phone') || ''),
      [delDueno ? 'unreadCustomer' : 'unreadOwner']: FieldValue.increment(1),
      // Los últimos ids ya contados (para no repetir).
      contados: [...(chat.get('contados') || []), id].slice(-20),
    };
    if (esElUltimo) {
      cambios.lastText = texto.slice(0, MAX_RESUMEN_CHAT);
      cambios.lastFrom = delDueno ? 'dueno' : 'cliente';
      cambios.lastAt = at;
      // Ya le contestaste: vuelve a poder mandar sus mensajes seguidos (ver firestore.rules).
      // La app del dueño ya lo hace al mandar; esto es por si es una versión vieja.
      if (delDueno) cambios.seguidos = 0;
    }
    tx.set(chatRef, cambios, { merge: true });
    return true;
  });
  if (!nuevo) return;

  const cuerpo = texto.length > 180 ? `${texto.slice(0, 177)}…` : texto;
  if (delDueno) {
    const config = (await db.collection('config').doc('app').get()).data() || {};
    const quien = String(config.contactName || '').trim() || 'Panaderoso';
    await avisarCliente(uid, `💬 ${quien}`, cuerpo, { data: { tipo: 'chat', chat: uid }, tag: 'chat' });
  } else {
    await avisarDueno(`💬 ${nombre}`, cuerpo, { data: { tipo: 'chat', chat: uid }, tag: `chat-${uid}` })
      .catch((e) => logger.warn('aviso de chat al dueño', e));
  }
});

// ---------------------------------------------------------------------------
// Borrar la cuenta (lo pide Google Play: el cliente la puede borrar desde la app).
// Se borra: la cuenta (correo y contraseña), sus datos (nombre, teléfono, direcciones,
// avisos, saldo a favor), sus reseñas, sus ideas de pan, los días que sugirió, su chat con el dueño
// y sus fotos (reseñas y capturas de pago).
// Se queda, sin nombre ni teléfono ni dirección: lo vendido en sus pedidos pasados
// (panes, montos y fecha) para las cuentas de la panadería, y la marca de "ya recibió
// el pan de bienvenida" de su domicilio para que la promoción no se repita.
// Con pedidos pendientes no se puede: primero se entregan o se cancelan.
// ---------------------------------------------------------------------------
exports.borrarCuenta = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('borrarCuenta', req);
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Inicia sesión para borrar tu cuenta.');
  if (await esDueno(uid)) {
    throw new HttpsError('failed-precondition', 'La cuenta del dueño no se borra desde la app.');
  }

  const db = getFirestore();
  const pedidos = await db.collection('orders').where('customerId', '==', uid).get();
  if (pedidos.docs.some((d) => PENDIENTES.includes(d.get('status')))) {
    throw new HttpsError('failed-precondition',
      'Tienes un pedido pendiente. Cuando te llegue (o si lo cancelas con nosotros) ya puedes borrar tu cuenta.');
  }

  // Pedidos pasados: quedan solo los panes, montos y fecha.
  const escritor = db.bulkWriter();
  for (const d of pedidos.docs) {
    escritor.update(d.ref, {
      customerName: 'Cuenta borrada',
      phone: '',
      address: '',
      addressNotes: '',
      notes: '',
      lat: null,
      lng: null,
      paymentProofPath: null,
      cuentaBorrada: true,
    });
  }
  for (const col of ['reviews', 'suggestions', 'dayRequests']) {
    const docs = await db.collection(col).where('customerId', '==', uid).get();
    docs.forEach((d) => escritor.delete(d.ref));
  }
  escritor.delete(db.collection('users').doc(uid));
  escritor.delete(db.collection('saldos').doc(uid));
  await escritor.close();

  // Su chat con el dueño (la conversación y todos sus mensajes).
  await db.recursiveDelete(db.collection('chats').doc(uid))
    .catch((e) => logger.warn('borrarCuenta chat', e));

  // Que ya no reciba la ubicación del repartidor.
  await db.collection('tracking').doc('current')
    .update({ viewers: FieldValue.arrayRemove(uid) })
    .catch(() => {});

  const bucket = getStorage().bucket();
  for (const carpeta of ['payment-proofs', 'review-photos']) {
    await bucket.deleteFiles({ prefix: `${carpeta}/${uid}/` })
      .catch((e) => logger.warn('borrarCuenta fotos', carpeta, e));
  }

  await getAuth().deleteUser(uid);
  logger.info('cuenta borrada', { pedidos: pedidos.size });
  return { ok: true };
});

// ---------------------------------------------------------------------------
// Mercadito: cuenta de la tablet del puesto (rol "caja")
// ---------------------------------------------------------------------------
// El dueño escribe el correo de la cuenta que va en la tablet. Esa cuenta abre
// directo la caja del mercadito: solo vende, no ve pedidos ni clientes.
// Si la cuenta no existe y el dueño da una contraseña, aquí se crea.
// Con quitar: true deja de ser caja (vuelve a ser una cuenta normal de cliente).
// Las ventas NO pasan por aquí: la tablet las guarda directo en Firestore para
// que funcione aunque haya mala señal (ver firestore.rules → marketSales).
exports.asignarCaja = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('asignarCaja', req);
  const yo = req.auth && req.auth.uid;
  if (!(await esDueno(yo))) {
    throw new HttpsError('permission-denied', 'Solo el dueño puede escoger la cuenta de la tablet.');
  }
  const datos = req.data || {};
  const email = String(datos.email || '').trim().toLowerCase();
  const password = typeof datos.password === 'string' ? datos.password : '';
  const quitar = datos.quitar === true;
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200) {
    throw new HttpsError('invalid-argument', 'Ese correo no es válido.');
  }

  let usuario;
  try {
    usuario = await getAuth().getUserByEmail(email);
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e;
    if (quitar) return { ok: true };
    if (password.length < 6) {
      throw new HttpsError('failed-precondition',
        'No hay cuenta con ese correo. Ponle una contraseña (6 letras o números o más) para crearla.',
        { sinCuenta: true });
    }
    usuario = await getAuth().createUser({ email, password, displayName: 'Mercadito' });
    logger.info('asignarCaja: cuenta nueva creada');
  }
  if (usuario.uid === yo) {
    throw new HttpsError('failed-precondition', 'Esa es tu cuenta de dueño. Usa otra para la tablet.');
  }

  const ref = getFirestore().collection('users').doc(usuario.uid);
  const actual = await ref.get();
  if (actual.get('role') === 'dueno') {
    throw new HttpsError('failed-precondition', 'Esa cuenta es de dueño. Usa otra para la tablet.');
  }
  if (quitar) {
    await ref.set({ role: FieldValue.delete(), email: FieldValue.delete() }, { merge: true });
    return { ok: true };
  }
  await ref.set({
    role: 'caja',
    email,
    name: actual.get('name') || 'Mercadito',
  }, { merge: true });
  return { ok: true };
});

// ---------------------------------------------------------------------------
// Protección contra trolls: bloquear clientes y confirmar el correo
// ---------------------------------------------------------------------------
// - Bloquear: el dueño bloquea una cuenta (en el chat o en Clientes) con
//   bloquearCliente. Queda users/{uid}.bloqueado = true: ya no puede pedir (aquí,
//   en revisarCliente), ni mandar mensajes, opiniones, ideas de pan ni pedir días,
//   ni ver por dónde va el repartidor (firestore.rules). Se guarda también la huella
//   de su correo (correosBloqueados): si borra su cuenta y hace otra con el mismo
//   correo, la cuenta nueva sale bloqueada.
// - Confirmar el correo: las cuentas creadas desde VERIFICAR_DESDE tienen que
//   confirmar su correo antes de pedir o escribir. Las de antes no (ya eran
//   clientes). Al crear su perfil, el servidor les pone users/{uid}.correoPorConfirmar
//   = true (marcarCuentaNueva), que es lo que revisan las reglas. El correo sale
//   del Gmail de la panadería (mandarVerificacion). Si a alguien no le llega, el
//   dueño lo puede confirmar a mano (confirmarCorreoCliente).
// - La cuenta del dueño y la de la caja del mercadito (tienen role) no se tocan.

// Medianoche del 12 de diciembre de 2026 en Monterrey. Igual que verifyEmailSince
// en lib/logic/account.dart.
const VERIFICAR_DESDE = Date.parse('2026-12-12T06:00:00Z');

const MENSAJE_BLOQUEADO = 'Esta cuenta está bloqueada y ya no puede hacer pedidos. '
  + 'Si crees que es un error, comunícate con Panaderoso.';
const MENSAJE_CONFIRMAR = 'Antes de pedir, confirma tu correo con el enlace que te mandamos. '
  + 'Si no te sale cómo, cierra la app por completo y ábrela otra vez.';

// Las cuentas nuevas (creadas desde VERIFICAR_DESDE) que no han confirmado su correo.
function debeConfirmarCorreo(cuenta) {
  if (!cuenta || cuenta.emailVerified) return false;
  const creada = Date.parse((cuenta.metadata && cuenta.metadata.creationTime) || '');
  return Number.isFinite(creada) && creada >= VERIFICAR_DESDE;
}

// Para guardar un correo sin guardarlo tal cual.
const huellaCorreo = (email) => crypto.createHash('sha256')
  .update(String(email || '').trim().toLowerCase()).digest('hex');

// Antes de cada pedido de un cliente: que no esté bloqueado y que ya haya
// confirmado su correo si su cuenta es nueva. Si no, lo rechaza con el motivo
// (las versiones viejas de la app enseñan el mensaje tal cual).
async function revisarCliente(uid) {
  const perfil = await getFirestore().collection('users').doc(uid).get();
  if (perfil.get('bloqueado') === true) {
    throw new HttpsError('failed-precondition', MENSAJE_BLOQUEADO, { bloqueado: true });
  }
  if (perfil.get('role')) return; // dueño o caja
  let cuenta;
  try {
    cuenta = await getAuth().getUser(uid);
  } catch (e) {
    logger.warn('revisarCliente: no se pudo leer la cuenta', e);
    return;
  }
  if (debeConfirmarCorreo(cuenta) || (perfil.get('correoPorConfirmar') === true && !cuenta.emailVerified)) {
    throw new HttpsError('failed-precondition', MENSAJE_CONFIRMAR, { verificar: true });
  }
}

// Al crear su perfil (users/{uid}) una cuenta nueva: si tiene que confirmar su
// correo, se le pone la marca; si su correo estaba bloqueado, sale bloqueada.
exports.marcarCuentaNueva = onDocumentCreated('users/{uid}', async (event) => {
  const datos = event.data?.data();
  if (!datos || datos.role) return;
  const { uid } = event.params;
  let cuenta;
  try {
    cuenta = await getAuth().getUser(uid);
  } catch (e) {
    logger.warn('marcarCuentaNueva: no se pudo leer la cuenta', e);
    return;
  }
  const cambios = {};
  if (debeConfirmarCorreo(cuenta)) cambios.correoPorConfirmar = true;
  if (cuenta.email) {
    const ya = await getFirestore().collection('correosBloqueados').doc(huellaCorreo(cuenta.email)).get();
    if (ya.exists) {
      cambios.bloqueado = true;
      cambios.bloqueadoEn = FieldValue.serverTimestamp();
    }
  }
  if (Object.keys(cambios).length === 0) return;
  await event.data.ref.set(cambios, { merge: true });
  logger.info('cuenta nueva marcada', { uid, ...cambios, bloqueadoEn: undefined });
});

// El dueño bloquea (o desbloquea, con bloquear: false) a un cliente.
// { uid, bloquear } → { ok }.
exports.bloquearCliente = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('bloquearCliente', req);
  const yo = req.auth && req.auth.uid;
  if (!(await esDueno(yo))) throw new HttpsError('permission-denied', 'Solo el dueño puede bloquear cuentas.');
  const d = req.data || {};
  const uid = d.uid;
  if (typeof uid !== 'string' || !uid || uid.includes('/') || uid.length > 128) {
    throw new HttpsError('invalid-argument', 'Falta el cliente.');
  }
  if (uid === yo) throw new HttpsError('failed-precondition', 'No te puedes bloquear a ti mismo 😅');
  const bloquear = d.bloquear !== false;
  const db = getFirestore();
  const ref = db.collection('users').doc(uid);
  const perfil = await ref.get();
  if (!perfil.exists) throw new HttpsError('failed-precondition', 'No encontramos a ese cliente (¿borró su cuenta?).');
  if (perfil.get('role')) throw new HttpsError('failed-precondition', 'Esa cuenta no es de un cliente.');

  let email = '';
  try {
    email = (await getAuth().getUser(uid)).email || '';
  } catch (e) {
    logger.warn('bloquearCliente: no se pudo leer la cuenta', e);
  }
  const lote = db.batch();
  if (bloquear) {
    lote.set(ref, { bloqueado: true, bloqueadoEn: FieldValue.serverTimestamp() }, { merge: true });
    if (email) lote.set(db.collection('correosBloqueados').doc(huellaCorreo(email)), { en: FieldValue.serverTimestamp() });
  } else {
    lote.set(ref, { bloqueado: FieldValue.delete(), bloqueadoEn: FieldValue.delete() }, { merge: true });
    if (email) lote.delete(db.collection('correosBloqueados').doc(huellaCorreo(email)));
  }
  // En la bandeja del chat sale "Bloqueado".
  const chat = db.collection('chats').doc(uid);
  if ((await chat.get()).exists) lote.set(chat, { bloqueado: bloquear ? true : FieldValue.delete() }, { merge: true });
  await lote.commit();
  // Que deje de ver por dónde va el repartidor (las reglas ya no lo dejan, esto es por si acaso).
  if (bloquear) {
    await db.collection('tracking').doc('current')
      .update({ viewers: FieldValue.arrayRemove(uid) })
      .catch(() => {});
  }
  logger.info(bloquear ? 'cliente bloqueado' : 'cliente desbloqueado', { uid });
  return { ok: true };
});

// El dueño confirma a mano el correo de un cliente (por ejemplo, si no le llega el
// correo y te habló por teléfono). { uid } → { ok }.
exports.confirmarCorreoCliente = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('confirmarCorreoCliente', req);
  if (!(await esDueno(req.auth && req.auth.uid))) {
    throw new HttpsError('permission-denied', 'Solo el dueño puede confirmar correos.');
  }
  const uid = (req.data || {}).uid;
  if (typeof uid !== 'string' || !uid || uid.includes('/') || uid.length > 128) {
    throw new HttpsError('invalid-argument', 'Falta el cliente.');
  }
  try {
    await getAuth().updateUser(uid, { emailVerified: true });
  } catch (e) {
    if (e.code === 'auth/user-not-found') throw new HttpsError('failed-precondition', 'Esa cuenta ya no existe.');
    throw e;
  }
  const ref = getFirestore().collection('users').doc(uid);
  if ((await ref.get()).get('correoPorConfirmar') === true) {
    await ref.update({ correoPorConfirmar: FieldValue.delete() });
  }
  logger.info('correo confirmado a mano', { uid });
  return { ok: true };
});

// El cliente ya tocó el enlace del correo: se le quita la marca de "falta confirmar"
// (las reglas ya lo dejaban por su sesión; esto es para que el dueño ya no vea el aviso
// en Clientes). → { verificado }.
exports.revisarCorreo = onCall({ enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('revisarCorreo', req);
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Inicia sesión.');
  const cuenta = await getAuth().getUser(uid);
  if (!cuenta.emailVerified) return { verificado: false };
  const ref = getFirestore().collection('users').doc(uid);
  if ((await ref.get()).get('correoPorConfirmar') === true) {
    await ref.update({ correoPorConfirmar: FieldValue.delete() });
  }
  return { verificado: true };
});

// Manda el correo para confirmar el correo de la cuenta, desde el Gmail de la panadería.
// → { ok, verificado? (ya estaba), espera? (ya se mandaron varios hace poco) }.
// Si falla, la app manda el correo normal de Firebase (también en español).
const MAX_VERIFICACION_POR_HORA = 3;

exports.mandarVerificacion = onCall({ secrets: [correoGmail, claveGmail], enforceAppCheck: EXIGIR_APP_CHECK }, async (req) => {
  anotarPase('mandarVerificacion', req);
  const uid = req.auth && req.auth.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Inicia sesión.');
  const cuenta = await getAuth().getUser(uid);
  if (cuenta.emailVerified) return { ok: true, verificado: true };
  const email = String(cuenta.email || '').trim().toLowerCase();
  if (!email) throw new HttpsError('failed-precondition', 'Tu cuenta no tiene correo.');

  const db = getFirestore();
  const refCuenta = db.collection('limitesCorreo').doc(`verificar-${uid}`);
  const refDia = db.collection('limitesCorreo').doc(`dia-${new Date().toISOString().slice(0, 10)}`);
  const permiso = await db.runTransaction(async (tx) => {
    const [porCuenta, porDia] = await tx.getAll(refCuenta, refDia);
    const ahora = Date.now();
    const recientes = (porCuenta.get('envios') || []).filter((t) => ahora - t < 3600 * 1000);
    if (recientes.length >= MAX_VERIFICACION_POR_HORA) return 'ya-se-mando';
    if ((porDia.get('total') || 0) >= MAX_POR_DIA) return 'limite-del-dia';
    tx.set(refCuenta, { envios: [...recientes, ahora] });
    tx.set(refDia, { total: FieldValue.increment(1) }, { merge: true });
    return 'ok';
  });
  if (permiso === 'ya-se-mando') return { ok: true, espera: true };
  if (permiso === 'limite-del-dia') throw new HttpsError('resource-exhausted', 'Muchos correos hoy.');

  let enlace;
  try {
    enlace = new URL(await getAuth().generateEmailVerificationLink(email));
  } catch (e) {
    console.error('No se pudo crear el enlace para confirmar', e);
    throw new HttpsError('internal', 'No se pudo crear el enlace.');
  }
  enlace.searchParams.set('lang', 'es');

  let nombre = '';
  try {
    const perfil = await db.collection('users').doc(uid).get();
    nombre = String(perfil.get('name') || '').trim().split(/\s+/)[0].slice(0, 40);
  } catch (_) { /* sin nombre */ }

  const { subject, html, text } = correoVerificacion({ nombre, enlace: enlace.toString() });
  const prueba = process.env.FUNCTIONS_EMULATOR === 'true';
  const remitente = (correoGmail.value() || '').trim() || 'panaderoso@example.com';
  const transporte = prueba
    ? nodemailer.createTransport({ jsonTransport: true })
    : nodemailer.createTransport({
      service: 'gmail',
      auth: { user: remitente, pass: (claveGmail.value() || '').replace(/\s/g, '') },
      connectionTimeout: 10000,
      greetingTimeout: 10000,
      socketTimeout: 20000,
    });
  try {
    const info = await transporte.sendMail({
      from: { name: 'Panaderoso', address: remitente },
      to: email,
      subject,
      html,
      text,
      attachments: [{ filename: 'oso.png', path: path.join(__dirname, 'imagenes', 'oso.png'), cid: 'oso' }],
    });
    if (prueba) console.log('CORREO_DE_PRUEBA', info.message);
  } catch (e) {
    console.error('No se pudo mandar el correo para confirmar', e);
    throw new HttpsError('unavailable', 'No se pudo mandar el correo.');
  }
  return { ok: true };
});
