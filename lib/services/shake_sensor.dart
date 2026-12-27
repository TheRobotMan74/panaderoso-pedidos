// Sensor de movimiento para el secreto del oso (agitar el celular).
// - Android: lee el acelerómetro directo de Android, sin plugins (así llega como
//   mejora automática y no hace falta APK nueva).
// - Web: el evento "devicemotion" del navegador (Android sí; en iPhone Safari
//   pide permiso, así que ahí se usa tocar 7 veces "Panaderoso").
// - App de iPhone: no se usa; el iPhone avisa solo (iphone_shake.dart).
// - Lo demás (pruebas en la compu): no hace nada.
export 'shake_sensor_stub.dart'
    if (dart.library.ffi) 'shake_sensor_android.dart'
    if (dart.library.js_interop) 'shake_sensor_web.dart';
