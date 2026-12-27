import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../services/repo.dart';
import 'format.dart';
import 'product_image.dart';
import 'theme.dart';
import 'widgets.dart';

/// El menú para quien todavía no tiene cuenta: ver los panes y sus precios, sin pedir.
///
/// Sale en la app de iPhone porque Apple no acepta apps que obliguen a crear cuenta solo
/// para ver lo que se vende (regla 5.1.1). Para pedir sí hace falta: el botón de abajo
/// regresa a la pantalla de entrar, ya en "Crea tu cuenta" (regresa true).
class MenuPreviewPage extends StatefulWidget {
  /// Los panes. Null = los de verdad.
  final Stream<List<Product>>? products;
  const MenuPreviewPage({super.key, this.products});

  @override
  State<MenuPreviewPage> createState() => _MenuPreviewPageState();
}

class _MenuPreviewPageState extends State<MenuPreviewPage> {
  late final _products = widget.products ?? Repo.instance.products();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Nuestro pan')),
      body: StreamBuilder<List<Product>>(
        stream: _products,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No se pudo abrir el menú. Revisa tu internet e intenta otra vez.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            );
          }
          final products = snap.data;
          if (products == null) return const Center(child: CircularProgressIndicator());
          return ReadableList(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            builder: (context, pad) => ListView.builder(
              padding: pad,
              itemCount: products.length,
              itemBuilder: (context, i) => FadeSlideIn(
                index: i,
                child: _PreviewCard(product: products[i]),
              ),
            ),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: MaxWidth(
          maxWidth: 480,
          child: HoneyButton(
            label: 'Crear mi cuenta para pedir',
            icon: Icons.person_add_alt_1_rounded,
            onPressed: () => Navigator.pop(context, true),
          ),
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  final Product product;
  const _PreviewCard({required this.product});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          ProductImage(url: product.imageUrl, name: product.name, size: 96, radius: 16),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(product.name, style: theme.textTheme.titleMedium),
                if (product.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(product.description, style: theme.textTheme.bodySmall),
                ],
                if (product.hasFlavors) ...[
                  const SizedBox(height: 2),
                  Text('Sabores: ${product.flavors.join(', ')}', style: theme.textTheme.bodySmall),
                ],
                const SizedBox(height: 8),
                Text(
                  product.available ? money(product.price) : '${money(product.price)} · Agotado por ahora',
                  style: theme.textTheme.titleLarge!.copyWith(color: Pan.caramelo, fontSize: 19),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
