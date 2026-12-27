// ¿La app del cliente está al día? Para pedir hay que tener la versión más nueva.
// La misma cuenta la hace la app antes de pedir (lib/logic/app_version.dart); aquí se
// vuelve a revisar para que una app vieja no pueda pedir aunque quiera.
//
// Cada versión publicada lleva un sello: la hora del cambio en main, en segundos
// (lib/services/app_code.dart). Lo más nuevo se anota en:
// - Android: version.json en la última versión de GitHub Releases (lo pone
//   .github/workflows/apk.yml): { apk: 90, mejoras: { "85": sello, "90": sello } },
//   el sello de la última mejora de cada APK.
// - Web: panaderoso.web.app/codigo.json (lo pone .github/workflows/web.yml): { codigo: sello }.

const VERSION_ANDROID = 'https://github.com/TheRobotMan74/panaderoso-pedidos/releases/latest/download/version.json';
const VERSION_WEB = 'https://panaderoso.web.app/codigo.json';

// Qué le falta a la app que pide. [app] es lo que manda la app al pedir
// ({ codigo, version, play } en Android, { codigo, web: true } en la web o
// { codigo, ios: true, armado } en la app de iPhone, que se actualiza por la App Store:
// a esa no se le exige ninguna versión).
// [android] es el version.json y [web] el sello de la web; null = no se sabe, y
// entonces no se bloquea (si GitHub no contesta, mejor dejar pedir que perder la venta).
// Regresa 'vieja' (la app es de antes de esta revisión y no manda nada), 'apk',
// 'mejora', 'web', o null si está al día.
function faltaActualizar(app, android, web) {
  if (!app || typeof app !== 'object') return android ? 'vieja' : null;
  if (app.ios === true) return null;
  const codigo = Number(app.codigo) || 0;
  if (app.web === true) return web && codigo < web ? 'web' : null;
  if (!android) return null;
  const instalada = Number(app.version) || 0;
  const apk = Number(android.apk) || 0;
  // Los de Google Play reciben las APK nuevas por Play (cuando Play las aprueba);
  // a ellos solo se les pide la última mejora de la APK que tienen.
  if (app.play !== true && instalada > 0 && apk > instalada) return 'apk';
  const mejoras = android.mejoras && typeof android.mejoras === 'object' ? android.mejoras : {};
  const necesita = Number(mejoras[String(instalada)]) || 0;
  return codigo < necesita ? 'mejora' : null;
}

// Lo que ve el cliente. Las apps viejas lo enseñan tal cual (no saben de esto).
const MENSAJES = {
  vieja: 'Para pedir necesitas la versión más nueva de la app. Ciérrala por completo y vuelve a abrirla '
    + '(a veces hay que hacerlo 2 veces).',
  mejora: 'Hay una versión nueva de la app. Ciérrala por completo y vuelve a abrirla para poder pedir.',
  apk: 'Hay una versión nueva de la app. Bájala para poder pedir (al abrir la app sale el botón «Descargar»).',
  web: 'Hay una versión nueva. Recarga la página para poder pedir.',
};

// version.json y codigo.json se guardan un minuto: no se leen en cada pedido.
const GUARDAR_MS = 60 * 1000;
const cache = new Map();

async function leer(url, leerFn) {
  const antes = cache.get(url);
  if (antes && Date.now() - antes.en < GUARDAR_MS) return antes.valor;
  let valor = null;
  try {
    const res = await leerFn(url, { signal: AbortSignal.timeout(5000), cache: 'no-store' });
    if (res.ok) {
      try {
        valor = await res.json();
      } catch (_) {
        valor = null; // No es JSON (por ejemplo, la página en vez del archivo): no se sabe.
      }
    } else if (res.status >= 500 && antes) {
      valor = antes.valor; // GitHub o Hosting fallando: se queda lo último que se supo.
    }
  } catch (e) {
    // Sin respuesta: se queda lo último que se supo (o nada) y se reintenta en 30 s.
    valor = antes ? antes.valor : null;
    cache.set(url, { valor, en: Date.now() - GUARDAR_MS / 2 });
    return valor;
  }
  cache.set(url, { valor, en: Date.now() });
  return valor;
}

// Lo más nuevo publicado: { android: version.json o null, web: sello o null }.
async function versionesPublicadas(leerFn = fetch) {
  const [android, web] = await Promise.all([leer(VERSION_ANDROID, leerFn), leer(VERSION_WEB, leerFn)]);
  const apk = android && Number(android.apk);
  const codigoWeb = web && Number(web.codigo);
  return {
    android: apk > 0 ? android : null,
    web: codigoWeb > 0 ? codigoWeb : null,
  };
}

module.exports = { faltaActualizar, versionesPublicadas, MENSAJES, VERSION_ANDROID, VERSION_WEB, _cache: cache };
