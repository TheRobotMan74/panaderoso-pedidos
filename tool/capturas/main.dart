// Las pantallas de la app con datos de ejemplo, para las fotos de la App Store y para ver cómo
// queda en un iPhone sin tener uno. NO va en la app real: solo la arma .github/workflows/capturas-iphone.yml.
//
//   flutter build ios --simulator --debug -t tool/capturas/main.dart
// La pantalla se elige con el archivo tmp/escena de la carpeta de la app (ver el workflow).
import 'dart:async';
import 'dart:io';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/cart.dart';
import 'package:panaderoso_pedidos/services/push.dart';
import 'package:panaderoso_pedidos/services/repo.dart';
import 'package:panaderoso_pedidos/ui/chat/chat_page.dart';
import 'package:panaderoso_pedidos/ui/customer/checkout_page.dart';
import 'package:panaderoso_pedidos/ui/customer/customer_home.dart';
import 'package:panaderoso_pedidos/ui/customer/my_orders_page.dart';
import 'package:panaderoso_pedidos/ui/customer/product_detail_page.dart';
import 'package:panaderoso_pedidos/ui/customer/tracking_page.dart';
import 'package:panaderoso_pedidos/ui/iphone.dart';
import 'package:panaderoso_pedidos/ui/location_picker_page.dart';
import 'package:panaderoso_pedidos/ui/login_page.dart';
import 'package:panaderoso_pedidos/ui/menu_preview_page.dart';
import 'package:panaderoso_pedidos/ui/profile_page.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';
import 'package:panaderoso_pedidos/ui/widgets.dart';

import 'datos.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es_MX');
  await cargaPanes();
  final escena = File('${Directory.systemTemp.path}/escena');
  runApp(Demo(escena: escena.existsSync() ? escena.readAsStringSync().trim() : 'menu'));
}

/// Una de las [escenas], con todo listo para la foto.
class Demo extends StatelessWidget {
  static const escenas = [
    'menu',
    'panes',
    'detalle',
    'pedido',
    'mapa',
    'pedidos',
    'chat',
    'casa',
    'perfil',
    'entrar',
    'sincuenta',
  ];

  final String escena;
  Demo({super.key, required this.escena}) {
    DemoData.scene = escena;
    Repo.instance = FakeRepo();
    Push.enabled.value = true;
    if (escena == 'panes') Timer(const Duration(seconds: 6), _bajaALosPanes);
  }

  /// Recorre el menú hasta que se vean los panes.
  static void _bajaALosPanes() {
    void busca(Element e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final lista = (e.state as ScrollableState).position;
        if (lista.axis == Axis.vertical && lista.maxScrollExtent > 0) {
          lista.jumpTo(420.0.clamp(0, lista.maxScrollExtent));
          return;
        }
      }
      e.visitChildren(busca);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(busca);
  }

  /// La página que va encima del menú (null = el menú solo).
  Widget? get _page {
    final user = demoUser.value!;
    return switch (escena) {
      'pedido' => CheckoutPage(
        user: user,
        cart: Cart()
          ..setQty(demoProducts[0], 3)
          ..setQty(demoProducts[1], 2)
          ..setQty(demoProducts[2], 1),
      ),
      'detalle' => ProductDetailPage(product: demoProducts[0], cart: Cart()..setQty(demoProducts[0], 2)),
      'mapa' => TrackingPage(order: orders.value.last, homeLat: homeLat, homeLng: homeLng),
      'pedidos' => Scaffold(
        appBar: AppBar(title: const Text('Mis pedidos')),
        body: MyOrdersPage(uid: user.uid, user: user, homeLat: homeLat, homeLng: homeLng),
      ),
      'chat' => ChatPage(customerId: user.uid, asOwner: false),
      'casa' => const LocationPickerPage(lat: homeLat, lng: homeLng),
      'perfil' => ProfilePage(uid: user.uid, existing: user, editing: true),
      'sincuenta' => const MenuPreviewPage(),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Panaderoso',
    debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: Push.messengerKey,
    theme: buildPanTheme(),
    builder: (context, child) => IphoneTouches(child: WideFrame(child: child ?? const SizedBox())),
    onGenerateInitialRoutes: (_) => [
      MaterialPageRoute<void>(
        builder: (_) => escena == 'entrar' || escena == 'sincuenta'
            ? const LoginPage()
            : CustomerHome(user: demoUser.value!),
      ),
      if (_page case final page?) MaterialPageRoute<void>(builder: (_) => page),
    ],
    onGenerateRoute: (_) => null,
  );
}
