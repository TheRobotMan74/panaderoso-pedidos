# Panaderoso: pedidos de pan a domicilio

App de Android y iPhone para pedir pan a domicilio. Es una sola app con dos roles:

- **Cliente:** ve el catálogo, arma su pedido, elige día y horario de entrega, paga por
  transferencia (sube la captura) o en efectivo al recibir, y recibe avisos del estado de su pedido.
  Con el botón **Chat** le escribe directo al dueño dentro de la app.
- **Dueño:** ve los pedidos en vivo, publica los días y horarios de entrega, ve la demanda por día
  y horario para planear las charolas, revisa capturas de transferencia y administra productos.
  Contesta los chats de sus clientes (ícono de dos globitos en el panel); todo el historial queda guardado.
  Con **Pedido sin app** (arriba en Pedidos y en el Historial) anota a mano lo que le piden por WhatsApp o en
  persona quienes no tienen la app: cuenta en el Historial, la Demanda y el cupo, pero sin avisos ni tarjeta de lealtad.

Hecha con Flutter y Firebase (Authentication, Firestore, Storage, Cloud Messaging y Functions).

## Descargar la APK

La APK más nueva está en
[Releases](https://github.com/TheRobotMan74/panaderoso-pedidos/releases/latest) como `panaderoso.apk`.
En los pull requests la APK queda en la pestaña **Actions**, como "panaderoso-apk".

## Actualizaciones sin reinstalar (Shorebird)

Cuando un cambio entra a `main`, GitHub decide solo cómo llega a los celulares:

- **Mejora** (lo normal): si el cambio es de pantallas o lógica, se manda como parche de
  [Shorebird](https://shorebird.dev). La app lo baja sola al abrirse y se ve la siguiente vez que se abre.
  Nadie instala nada. La mejora queda anotada en las notas de la última versión en Releases.
- **APK nueva**: si cambió algo que un parche no puede llevar (plugins, permisos, cosas de Android, imágenes),
  se publica una APK nueva en Releases y la app muestra "Hay una versión nueva" con un botón para bajarla.
- **Nada**: si el cambio no toca la app (funciones, reglas, este README).

Para forzar una APK nueva: **Actions → APK → Run workflow**, marca "Armar APK nueva" y dale **Run workflow**.
En la app del dueño, abajo en **Ajustes**, se ve la versión y la mejora puestas (por ejemplo "Versión 25 · mejora 2").

Configuración (una sola vez): crear cuenta gratis en <https://console.shorebird.dev>, crear una API key
(menú de la cuenta → **API keys** → **Create API key**, permiso **Full access**, vence en 1 año) y guardarla
como secreto `SHOREBIRD_TOKEN` del repositorio. La primera vez GitHub crea la app en Shorebird y guarda
`shorebird.yaml` en `main`. Sin el secreto, todo funciona como antes (APK nueva en cada cambio).

Plan gratis de Shorebird: 5,000 instalaciones de mejoras al mes (cada celular que recibe una mejora cuenta una).
Si se pasa, las mejoras dejan de llegar hasta el mes siguiente; no cobran extra. La API key vence al año: hay que
crear otra y reemplazar el secreto.

### Subir el número de versión (1.0.0 → 1.1.0)

Es el número que enseña Google Play. Las mejoras no lo cambian; solo cambia con una APK nueva:

1. En `pubspec.yaml`, sube `version:` (deja el `+1`; ese lo pone GitHub). El último número es para arreglos
   (1.1.1), el de en medio para funciones nuevas (1.2.0) y el primero para un cambio muy grande (2.0.0).
2. Al entrar a `main`, GitHub arma la APK nueva y su paquete para Google Play
   (**Actions → APK →** la corrida **→ Artifacts → panaderoso-google-play-vN**).
3. Sube el `panaderoso.aab` en Play Console → **Producción → Crear versión nueva**.

Quien tenga la APK de GitHub tiene que bajar la nueva para poder pedir (ver abajo), y las mejoras siguientes
solo les llegan a los de Google Play cuando ya tienen la versión nueva. Por eso conviene hacerlo de vez en
cuando, con varias novedades juntas, y no en cada cambio.

### Para pedir hay que tener la versión más nueva

Cada mejora, APK o versión web lleva un sello (la hora del cambio; `lib/services/app_code.dart`, lo pone GitHub
al armar). GitHub anota el más nuevo en `version.json` (dentro de la última versión de Releases) y la web en
`panaderoso.web.app/codigo.json`. Si la app de un cliente está vieja, en lugar de "Hacer pedido" le sale el
botón para actualizar (bajar la mejora y cerrar y abrir la app, bajar la APK nueva o recargar la página), y el
servidor (`functions/version.js`, en `hacerPedido`) tampoco le deja pedir. Los de Google Play solo necesitan la
última mejora de la APK que tienen (las APK nuevas les llegan por Play). Si GitHub no contesta, se deja pedir.
El dueño lo puede apagar en **Ajustes → Versión de la app** si algo falla (por ejemplo, si se acaban las
instalaciones de mejoras del mes).

## Configurar Firebase (una sola vez)

1. Entra a <https://console.firebase.google.com> con tu cuenta de Google y crea el proyecto `panaderoso`.
2. Cambia al plan **Blaze** (pago por uso). Lo piden Storage y las notificaciones automáticas.
   Con el uso de una panadería normalmente queda dentro de lo gratuito; pon una alerta de presupuesto de $1 USD.
3. **Authentication** → Comenzar → activa **Correo electrónico/contraseña**.
4. **Firestore Database** → Crear base de datos → modo producción.
5. **Storage** → Comenzar.
6. Configuración del proyecto → **Agregar app** → Android → nombre del paquete `mx.panaderoso.pedidos`.
   Descarga `google-services.json`: con sus datos se llena `lib/firebase_options.dart`.
   (Ya hecho: el archivo está en `android/app/` y `.firebaserc` apunta al proyecto `panaderoso`.)
7. Publicar reglas, índices y funciones desde esta carpeta:

   ```sh
   npm install -g firebase-tools
   firebase login
   (cd functions && npm install)
   firebase deploy
   ```

8. Hazte dueño: crea tu cuenta en la app, y en Firestore abre `users/<tu id>` y agrega el campo
   `role` con el valor `dueno`. Cierra y abre la app.

## Correo para cambiar la contraseña

"Olvidé mi contraseña" manda un correo con el oso y los colores de la app (`functions/correo.js`),
desde el Gmail de la panadería. Necesita dos secretos de Firebase (no van en el código):

```sh
firebase functions:secrets:set CORREO_GMAIL   # el Gmail de la panadería
firebase functions:secrets:set CLAVE_GMAIL    # su "contraseña de aplicación" de 16 letras
```

La contraseña de aplicación se crea en <https://myaccount.google.com/apppasswords>
(pide tener activada la verificación en dos pasos). Si el Gmail falla, la app manda
el correo normal de Firebase, también en español.

## Firma de la APK

Para que cada APK nueva se instale encima de la anterior, GitHub firma con una llave fija.
Se configura con tres secretos del repositorio (Settings → Secrets and variables → Actions):
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD` y `ANDROID_KEY_ALIAS`.
Sin ellos, la APK se firma con una llave de pruebas que cambia en cada armado.

## Diseño

Estilo cálido de panadería, con los colores del oso del ícono: miel y caramelo sobre papel crema.

- Colores, letras y transiciones: `lib/ui/theme.dart`. Letras Fraunces (títulos) y Nunito (texto),
  incluidas en `assets/fonts/` (licencia OFL) para que se vean igual sin internet.
- Piezas reutilizables y animaciones (tarjetas, botón de miel, esqueletos de carga, cascada al aparecer,
  oso flotando, puntito "en vivo"): `lib/ui/widgets.dart`.
- Las animaciones solo usan opacidad, movimiento y escala (baratas en celulares sencillos) y se apagan solas
  si el celular tiene activado "Quitar animaciones" en Accesibilidad.

## Datos

| Colección | Qué guarda | Quién escribe |
| --- | --- | --- |
| `users/{uid}` | nombre, teléfono, dirección, `lat`/`lng` de la casa, `role`, tokens de avisos | cada usuario (el `role` solo desde la consola) |
| `products/{id}` | nombre, precio, foto, disponible | dueño |
| `deliveryDays/{AAAA-MM-DD}` | abierto, horarios, hora límite para pedir | dueño |
| `orders/{id}` | productos, día, horario, pago, captura, estado, `lat`/`lng`, `nearNotified` | cliente crea; dueño actualiza |
| `config/app` | datos bancarios, reglas de envío, `nearAlertMeters` | dueño |
| `tracking/current` | reparto en vivo: ubicación del repartidor, día, `viewers` (clientes con pedido ese día) | dueño; solo lo leen los `viewers` |
| `markets/{id}` | mercadito: fecha, lugar, abierto, panes que llevas (con sabores y precio de ese día) | dueño; la tablet (`role: caja`) solo lee |
| `marketSales/{id}` | ventas del mercadito: panes, total, efectivo/transferencia, con cuánto pagó, cancelada | tablet o dueño crean; la tablet solo cancela |

Las reglas de seguridad están en `firestore.rules` y `storage.rules`.

## Mapa y reparto en vivo

- El cliente marca su casa en Google Maps al registrarse (las cuentas viejas lo hacen una vez al abrir la app).
  La búsqueda y la dirección escrita usan el buscador del celular, de Android o de Apple (gratis).
- **Empezar a repartir** (pestaña Pedidos del dueño) comparte la ubicación con un servicio en primer
  plano (notificación fija; solo permiso "mientras se usa la app"). Escribe cada ~30 m y como mucho
  cada 10 s. Se apaga solo al entregar el último pedido del día.
- La función `avisoRepartidorCerca` avisa a cada cliente una vez cuando el repartidor está a
  `nearAlertMeters` (1000 m por omisión) de su casa.
- La llave de Google Maps va en `android/gradle.properties` como `MAPS_API_KEY`, restringida a
  `mx.panaderoso.pedidos` + la huella SHA-1 de la llave de firma y solo a "Maps SDK for Android".

## App de iPhone

Es la misma app (carpeta `ios/`), con el mismo Firebase. Se arma en una Mac de GitHub: no hace falta tener una.

- La acción **iPhone** (`.github/workflows/ios.yml`) revisa en los pull requests que se pueda armar y que abra
  en un iPhone simulado; la foto queda en Artifacts → `captura-iphone`.
- La acción **Capturas de iPhone** toma las fotos para la App Store con datos de ejemplo (`tool/capturas`). También
  sirve para ver cómo quedan las pantallas sin tener un iPhone.
- Lo que cambia contra Android (`lib/services/device.dart` dice en cuál está): el reparto en vivo se hace
  solo desde el Android (el iPhone no pide la ubicación en segundo plano), se regresa deslizando desde la orilla,
  el teclado se esconde al tocar fuera (`lib/ui/iphone.dart`) y se puede ver el menú sin cuenta
  (`lib/ui/menu_preview_page.dart`, lo pide Apple).
- La acción **App Store** (`.github/workflows/appstore.yml`) la firma y la sube a App Store Connect (TestFlight).
  Se corre a mano: Actions → App Store → Run workflow. Usa la llave de Apple en los secretos `APPLE_API_KEY`,
  `APPLE_API_KEY_ID` y `APPLE_API_ISSUER_ID`; no hay certificados que renovar, porque cada subida hace el suyo (Apple avisa por correo que se borró el anterior). La
  firma normal de Xcode no sirve: el nombre de la cuenta lleva acentos y App Store Connect la rechaza
  (`scripts/firmar-iphone.sh`).
- La ficha de la App Store (textos, fotos, edad, notas para los revisores) vive en `tienda/iphone`. La sube la acción
  **Ficha de la App Store** (`.github/workflows/ficha-iphone.yml`), también a mano; con la casilla marcada, además la
  manda a revisión de Apple. También abre las versiones de prueba (TestFlight) al dueño de la cuenta. La contraseña de la cuenta de prueba va en el secreto `APPLE_DEMO_CLAVE`. Las fotos se
  arman con `node tienda/iphone/armar-fotos.js CARPETA` a partir de las de **Capturas de iPhone**.
- Versiones nuevas: las da la App Store. A los de iPhone no se les exige la última para pedir (`functions/version.js`).
- Llave del mapa: `GoogleMapsApiKey` en `ios/Runner/Info.plist`, limitada a esta app y a "Maps SDK for iOS".
- Privacidad: `ios/Runner/PrivacyInfo.xcprivacy` dice qué datos usa la app; si cambia, también se
  cambia en la ficha de la App Store y en `web/privacidad.html`.

**Preparación (una sola vez, en Cloud Shell):** `bash scripts/preparar-iphone.sh`. Da de alta la app de iPhone en
Firebase y crea la llave del mapa. Al final imprime los tres datos que van en `lib/firebase_options.dart` e `Info.plist`.

## Versión web

Para quien no quiere bajar la app: **https://panaderoso.web.app**, en cualquier navegador. En iPhone, con
«Compartir → Agregar a pantalla de inicio» queda como app, con el ícono del oso, y ahí también le llegan
los avisos (iOS 16.4 o más nuevo).

- Es la misma app de clientes (catálogo, cupos, pedido, captura de transferencia, mapa de la casa,
  ver dónde va el pedido y avisos). El panel del dueño sigue solo en Android.
- La acción **Web** de GitHub (`.github/workflows/web.yml`) la arma y la publica sola cada vez que
  algo de la app entra a `main`. No hay que reinstalar nada: al abrirla ya trae lo más nuevo.
- La pantalla de entrar invita a bajar la app, con los botones de App Store y Google Play
  (`lib/web/app_promo.dart`). Ya con la sesión iniciada, en el celular sale un aviso arriba con el botón a su
  tienda (`lib/web/web_app_banner.dart`); con la ✕ ya no vuelve a salir.
- Lo que solo es de la web vive en `lib/web/` y `web/`. En Android todo queda igual (cada cambio
  revisa `kIsWeb`).
- Buscar dirección: en la web se usa OpenStreetMap (Nominatim), gratis y sin llave.
- Datos de Firebase: los da Firebase Hosting en `/__/firebase/init.json`; no se copian al código.
- Llaves de la web (`lib/web/web_config.dart`): mapa (Maps JavaScript API, solo sirve en
  panaderoso.web.app) y reCAPTCHA para App Check (modo monitoreo, igual que Android).
- La configuración de Hosting está aparte, en `hosting/`, para que `firebase deploy` en Cloud Shell
  siga sin tocar la página.

**Preparación (una sola vez, en Cloud Shell):** `bash scripts/preparar-web.sh`. Da de alta la app web,
crea las dos llaves, deja ver las fotos y le da permiso a GitHub de publicar (sin contraseñas, solo
desde `main`). Al final imprime las dos llaves para ponerlas en `lib/web/web_config.dart`.

## Mercadito (la tablet como caja)

Para vender en un puesto: el dueño abre el mercadito con cuántas piezas lleva de cada pan
(Panel → ícono de bolsa → **Abrir mercadito**) y la tablet hace de caja.

- **Tablet del puesto:** en Mercadito → Tablet del puesto se escribe el correo de otra cuenta
  (función `asignarCaja`; si no existe, la crea con la contraseña que pongas). Esa cuenta tiene
  `role: caja` y al entrar abre directo la caja: no ve pedidos ni clientes, no pide dirección.
  El dueño también puede abrir la caja en su celular (**Abrir la caja aquí**).
- **Venta:** cada toque a un pan (o a un sabor de dona) es una pieza; no deja pasar de lo que queda.
  "Cobrar" → efectivo (con cálculo de cambio) o transferencia (muestra la CLABE de Ajustes).
- **Sin señal:** las ventas se escriben directo en Firestore (sin funciones), así que con mala señal
  se guardan en la tablet y se suben solas; arriba se ve "N por subir". Por eso las reglas no revisan
  si el mercadito sigue abierto.
- **Cuentas:** lo vendido se ve en vivo en el panel; al cerrar el mercadito pasa al Historial y se
  suma a lo vendido del mes. No se mezcla con Pedidos, Ruta ni Demanda.
- Código: `lib/logic/market.dart` (cuentas, lo que queda, cambio) y `lib/ui/market/`.

## Ventas (números del negocio)

Panel → **Demanda** → tarjeta "Ventas de esta semana" (arriba) → pantalla **Ventas**.

- Semana (lunes a domingo), mes o año, con flechas para ir atrás. Compara contra el periodo
  anterior; si el de hoy va a la mitad, contra los mismos días ("a estas alturas").
- Cuenta como vendido lo **entregado** (igual que el Historial) más el mercadito (café incluido) y
  los pedidos anotados a mano. Lo que falta entregar sale aparte como "por entregar".
- Tarjetas: lo vendido, "Lo que dicen tus números" (frases con lo importante), gráfica por día/mes
  (a domicilio y mercadito), cobro (cobrado, por cobrar, efectivo, transferencia, envíos), qué pan
  sale más (con sabores), días y horarios más fuertes, mejores clientes (nuevos y sin app) y cuánto
  se vendió de lo que llevaste al mercadito.
- Lee `orders`, `marketSales` y `markets` completos (solo el dueño); no usa funciones ni reglas nuevas.
- Código: `lib/logic/sales.dart` (las cuentas) y `lib/ui/owner/sales_page.dart`.

### Ganancia real

En Ventas, la tarjeta **Ganancia real**: lo vendido menos los insumos y la gasolina del reparto.

- El costo de cada pan (y del café del mercadito) sale de su receta y del precio actual de cada insumo
  (ver "Insumos y recetas"). También se puede escribir a mano.
- Los insumos de las piezas regaladas (lealtad, bienvenida) también se restan.
- Cada costo cuenta desde su día: lo vendido antes se queda con la receta y los precios de ese día
  (o "Para todo", para corregir un error).
- Gasolina (se puede apagar): la ruta más corta de cada reparto desde el punto de salida (y de regreso si
  así está en Ajustes), en línea recta × 1.3, por el precio por km (vacío = el del envío). Es aproximada.
- Panes sin costo no se restan y se avisa. Tarjeta "Lo que te deja cada pan" con la ganancia por pan.
- Datos en `config/costos` (solo el dueño lo puede leer; ver `firestore.rules`).
  Código: `lib/logic/costs.dart` y `lib/ui/owner/costs_page.dart`.

### Insumos y recetas

En **Ventas → tarjeta "Tus insumos"** (o el ícono de arriba, o **Ajustes → Insumos, recetas y ganancia**).

- **Inventario**: cuánto hay de cada insumo, qué hay que comprar y para cuánto alcanza.
- **Recetario**: ingredientes y cantidades de cada pan por tanda, con su costo por pieza. "Otras recetas" son
  de panes que no están en el catálogo.
- **Compras**: al anotar una sube el inventario y cambia el precio del insumo, y con él el costo de cada pan.
- Lo que hay **no se guarda**, se calcula: lo último que contaste + compras después de ese conteo − lo que
  llevan los panes que ya salieron. Por eso cancelar, mover o corregir un pedido o una compra se arregla solo.
- La app no registra cuándo se hornea, así que cada pan baja sus insumos **una sola vez, cuando sale**: pedido
  entregado, o vendido o regalado en el mercadito. Lo pendiente se ve aparte ("lo que falta entregar"), y el pan
  que se horneó y no salió se anota con "Anotar pan que no se vendió".
- Al contar se dice hasta qué día ya está horneado, porque se hornea el día antes: ese pan no se vuelve a restar.
- **Traer datos de mi hoja**: se pega un texto (JSON con `"panaderoso": "insumos-1"`) con insumos, compras y
  recetas. Se puede repetir sin duplicar. Los datos reales del negocio no van en este repositorio, que es público.
- Datos: `insumos`, `compras` y `mermas` (solo el dueño; ver `firestore.rules`) y las recetas en `config/costos`.
  Hay que publicar las reglas: `firebase deploy --only firestore:rules`.
- Código: `lib/logic/insumos.dart`, `inventory.dart`, `insumos_import.dart`, `units.dart` y
  `lib/ui/owner/supplies_page.dart`, `purchases_page.dart`, `supply_*.dart`, `waste_sheet.dart`.

## Dinero (gastos e ingresos, también personales)

Panel → pestaña **Dinero**. Todo lo que entra y sale, de la panadería y personal, en un solo lugar.
(Los **productos** se cambian desde **Ajustes → Tus productos**.)

- **Anotar**: se escribe "gasolina 500" y se llena solo el monto, si entró o salió, de quién es y la categoría
  (aprende de lo que ya se anotó). "Lo que más repites" se anota con un toque.
- **Ticket con insumos**: cada insumo se guarda como compra (sube el inventario y cambia el precio) y lo que
  sobra del total queda como gasto. Cada peso se guarda **una sola vez**: o es compra o es movimiento.
- El pan cobrado entra solo: pedidos entregados y pagados, y ventas del mercadito. Lo entregado sin pagar sale
  aparte como "Falta cobrar". Las compras anotadas en Insumos también salen aquí solas.
- Todo / Panadería / Personal, por semana, mes o año, con "En qué se va" por categoría.
- Es dinero que entró y salió; la ganancia por pan sigue en Ventas y no cambia con lo que se anota aquí.
- Datos: `movimientos` (solo el dueño; ver `firestore.rules`). Hay que publicar las reglas:
  `firebase deploy --only firestore:rules`. Los datos reales no van en este repositorio, que es público.
- Código: `lib/logic/money.dart`, `lib/ui/owner/money_page.dart` y `money_editor.dart`.

## Costo de envío

`lib/logic/shipping.dart`: km de ida × precio por km ($2.80, gasolina del Aveo) × porcentaje
según piezas (1: 100%, 2 a 5: 25%, 6 o más: gratis), redondeado a $5.
En la fase 1 el envío es gratis; el cobro por distancia se conecta en la fase 2 con el mapa.

## Desarrollo

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
flutter build web --release   # versión web (iPhone)
```
