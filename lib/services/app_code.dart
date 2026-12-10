/// Sello de este código de la app: la hora (en segundos) del cambio en main con el
/// que se armó. Lo pone la acción de GitHub justo antes de armar cada APK, mejora o
/// versión web (.github/workflows/apk.yml y web.yml), así cada versión publicada
/// tiene uno más grande que la anterior.
///
/// Aquí se queda en 0: así se ven las versiones armadas a mano o en las pruebas.
/// No cambies esta línea a mano (la acción la busca tal cual).
const int kAppCode = 0;
