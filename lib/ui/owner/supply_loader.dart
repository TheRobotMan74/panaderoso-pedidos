import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../logic/costs.dart';
import '../../logic/insumos.dart';
import '../../services/repo.dart';

/// Lo que se lee de los insumos: catálogo con precios, costos con receta y pan
/// que no se vendió.
class SupplyData {
  final SupplyBook book;

  /// Ya con los precios de las compras.
  final CostBook costs;
  final List<Waste> waste;

  /// No se pudieron leer los insumos (falta publicar las reglas, o no hay señal).
  final Object? error;

  const SupplyData({required this.book, required this.costs, this.waste = const [], this.error});
}

/// Junta en vivo insumos, compras, costos y mermas en un solo [SupplyData].
/// Mientras cargan, [builder] recibe null. Si los insumos no se pueden leer, los
/// costos siguen funcionando como se guardaron.
class SupplyLoader extends StatefulWidget {
  final Widget Function(BuildContext context, SupplyData? data) builder;
  const SupplyLoader({super.key, required this.builder});

  @override
  State<SupplyLoader> createState() => _SupplyLoaderState();
}

class _SupplyLoaderState extends State<SupplyLoader> {
  final _subs = <StreamSubscription<Object?>>[];
  List<Supply>? _supplies;
  List<Purchase>? _purchases;
  List<Waste>? _waste;
  CostBook? _costs;
  Object? _error;

  /// Se arma una sola vez por cambio (la pantalla se redibuja seguido).
  SupplyData? _data;

  @override
  void initState() {
    super.initState();
    final repo = Repo.instance;
    _listen(repo.costs(), (v) => _costs = v, () => _costs = const CostBook());
    _listen(repo.supplies(), (v) => _supplies = v, () => _supplies = const [], main: true);
    _listen(repo.purchases(), (v) => _purchases = v, () => _purchases = const []);
    _listen(repo.waste(), (v) => _waste = v, () => _waste = const []);
  }

  void _listen<T>(Stream<T> stream, void Function(T) set, void Function() failed, {bool main = false}) {
    _subs.add(
      stream.listen(
        (v) => _change(() {
          set(v);
          if (main) _error = null;
        }),
        onError: (Object e) => _change(() {
          failed();
          if (main) _error = e;
        }),
      ),
    );
  }

  void _change(VoidCallback set) {
    if (!mounted) return;
    setState(() {
      set();
      final s = _supplies, p = _purchases, c = _costs, w = _waste;
      if (s == null || p == null || c == null || w == null) return;
      final book = SupplyBook(supplies: s, purchases: p);
      _data = SupplyData(book: book, costs: c.withSupplies(book), waste: w, error: _error);
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _data);
}
