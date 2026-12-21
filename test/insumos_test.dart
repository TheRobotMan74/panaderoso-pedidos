import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:panaderoso_pedidos/logic/costs.dart';
import 'package:panaderoso_pedidos/logic/insumos.dart';
import 'package:panaderoso_pedidos/logic/insumos_import.dart';
import 'package:panaderoso_pedidos/logic/inventory.dart';
import 'package:panaderoso_pedidos/logic/market.dart' show marketGift;
import 'package:panaderoso_pedidos/logic/sales.dart';
import 'package:panaderoso_pedidos/models.dart';
import 'package:panaderoso_pedidos/ui/owner/costs_page.dart';
import 'package:panaderoso_pedidos/ui/owner/purchases_page.dart';
import 'package:panaderoso_pedidos/ui/owner/sales_page.dart';
import 'package:panaderoso_pedidos/ui/owner/supplies_page.dart';
import 'package:panaderoso_pedidos/ui/owner/supply_count_page.dart';
import 'package:panaderoso_pedidos/ui/owner/supply_editor.dart';
import 'package:panaderoso_pedidos/ui/owner/supply_import_page.dart';
import 'package:panaderoso_pedidos/ui/owner/supply_loader.dart';
import 'package:panaderoso_pedidos/ui/theme.dart';

// Todos los datos son inventados.

/// Lunes 21 de diciembre de 2026.
final _now = DateTime(2026, 12, 21, 10);
const _hoy = '2026-12-21';

const _choc = 'choc';
const _dona = 'dona';

int _ms(int day, [int hour = 9]) => DateTime(2026, 12, day, hour).millisecondsSinceEpoch;

StockCount _count(double qty, {int day = 21, int hour = 9, String? baked}) =>
    StockCount(qty: qty, date: '2026-12-$day', at: _ms(day, hour), bakedThrough: baked ?? '2026-12-$day');

Supply _harina({StockCount? count, double minimum = 0}) => Supply(
  id: 'harina',
  name: 'Harina',
  category: 'Harinas',
  packName: 'Bulto 10 kg',
  packSize: 10000,
  prices: const [ManualPrice(price: 200, content: 10000)],
  count: count,
  minimum: minimum,
);

Supply _bolsas({StockCount? count}) => Supply(
  id: 'bolsas',
  name: 'Bolsas',
  category: 'Empaque',
  unit: CostUnit.pza,
  packSize: 100,
  prices: const [ManualPrice(price: 40, content: 100)],
  count: count,
);

Purchase _buy(
  String supply,
  int day, {
  double packs = 1,
  double size = 10000,
  double total = 200,
  int hour = 12,
  String? id,
}) => Purchase(
  id: id ?? '$supply-$day-$hour',
  supplyId: supply,
  supplyName: supply,
  date: '2026-12-${'$day'.padLeft(2, '0')}',
  at: _ms(day, hour),
  packs: packs,
  packSize: size,
  total: total,
);

/// Tanda de 10: 1 kg de harina y 10 bolsas. Con harina a $20/kg: $20 + $4 = $24 → $2.40.
Recipe _recipe(SupplyBook book, {double harina = 1, int pieces = 10, double extra = 0}) => Recipe(
  pieces: pieces,
  extra: extra,
  ingredients: [
    Ingredient.of(book['harina']!, useQty: harina, useUnit: CostUnit.kg, book: book),
    Ingredient.of(book['bolsas']!, useQty: pieces.toDouble(), useUnit: CostUnit.pza, book: book),
  ],
);

CostBook _costs(SupplyBook book, {Recipe? recipe}) {
  final r = recipe ?? _recipe(book);
  return CostBook(
    items: {
      _choc: const ItemCost(
        id: _choc,
        name: 'Chocolatín',
      ).withCost(r.perPieceOn(book)!, today: '2026-12-01', recipe: r, follow: true),
    },
    gas: false,
    supplies: book,
  );
}

BakeryOrder _o(
  String date, {
  int qty = 10,
  OrderStatus status = OrderStatus.entregado,
  String product = _choc,
  String? gift,
}) => BakeryOrder(
  id: '$date-$qty-$product',
  customerId: 'ana',
  customerName: 'Ana',
  phone: '',
  address: '',
  items: [
    OrderItem(
      productId: product,
      name: product == _choc ? 'Chocolatín' : 'Dona',
      price: 35,
      qty: qty,
      gift: gift,
    ),
  ],
  deliveryDate: date,
  slot: '08:00',
  paymentMethod: PaymentMethod.efectivo,
  status: status,
);

MarketSale _sale(String date, int qty, {String market = 'm', bool cancelled = false, String? gift}) =>
    MarketSale(
      id: '$date-$qty',
      marketId: market,
      date: date,
      items: [OrderItem(productId: _choc, name: 'Chocolatín', price: 35, qty: qty, gift: gift)],
      total: 35.0 * qty,
      cancelled: cancelled,
    );

Inventory _inv(
  SupplyBook book, {
  CostBook? costs,
  List<BakeryOrder> orders = const [],
  List<MarketSale> sales = const [],
  Market? open,
  List<Waste> waste = const [],
  DateTime? now,
}) => Inventory.compute(
  book: book,
  costs: costs ?? _costs(book),
  orders: orders,
  sales: sales,
  openMarket: open,
  waste: waste,
  now: now ?? _now,
);

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_MX');
    // Las letras de verdad: con las de prueba (cuadros anchos) no se sabe si algo cabe.
    for (final (family, files) in [
      ('Nunito', ['Nunito-Regular', 'Nunito-SemiBold', 'Nunito-Bold', 'Nunito-ExtraBold']),
      ('Fraunces', ['Fraunces-SemiBold', 'Fraunces-Bold']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(rootBundle.load('assets/fonts/$f.ttf'));
      }
      await loader.load();
    }
  });

  group('cantidades', () {
    test('se escriben en la unidad que mejor se lee', () {
      expect(qtyLabel(6800, CostUnit.g), '6.8 kg');
      expect(qtyLabel(350, CostUnit.g), '350 g');
      expect(qtyLabel(12500, CostUnit.ml), '12.5 L');
      expect(qtyLabel(1, CostUnit.pza), '1 pza');
      expect(qtyLabel(1250, CostUnit.pza), '1,250 pzas');
      expect(qtyLabel(0, CostUnit.g), '0 g');
      expect(plainNumber(-0.001), '0');
      expect(plainNumber(1000), '1,000');
    });

    test('ids de insumos: sin acentos y sin repetirse', () {
      expect(slugOf('Crema para batir (Vaquita)'), 'crema-para-batir-vaquita');
      expect(newSupplyId('Azúcar', ['azucar']), 'azucar-2');
    });
  });

  group('precios', () {
    test('manda la última compra; antes de comprar, el precio puesto a mano', () {
      final b = SupplyBook(
        supplies: [_harina()],
        purchases: [_buy('harina', 10, total: 250), _buy('harina', 15, packs: 2, total: 440)],
      );
      expect(b.priceOf('harina'), closeTo(0.022, 1e-9));
      expect(b.packPriceOf('harina'), closeTo(220, 1e-6));
      expect(b.priceOf('harina', '2026-12-09'), closeTo(0.020, 1e-9));
      expect(b.priceOf('harina', '2026-12-10'), closeTo(0.025, 1e-9));
      expect(b.lastChangeOf('harina'), closeTo(-0.12, 1e-9));
      expect(b.changeOf(b.purchases.last), isNull);
      expect(b.priceOf('no-existe'), isNull);
    });

    test('una compra vieja anotada después no cambia el precio de hoy', () {
      final b = SupplyBook(
        supplies: [_harina()],
        purchases: [
          _buy('harina', 15, total: 220),
          Purchase(
            id: 'x',
            supplyId: 'harina',
            date: '2026-12-02',
            at: _ms(20),
            packs: 1,
            packSize: 10000,
            total: 300,
          ),
        ],
      );
      expect(b.packPriceOf('harina'), closeTo(220, 1e-6));
    });

    test('una compra sin lo que trae no descompone el precio', () {
      final b = SupplyBook(supplies: [_harina()], purchases: [_buy('harina', 15, size: 0, total: 90)]);
      expect(b.packPriceOf('harina'), closeTo(200, 1e-6));
    });
  });

  group('costo con receta', () {
    test('se mueve solo con cada compra, y lo ya vendido se queda igual', () {
      final before = SupplyBook(supplies: [_harina(), _bolsas()]);
      final costs = _costs(before);
      expect(costs.currentOf(_choc), closeTo(2.40, 1e-9));
      final after = before.withPurchase(_buy('harina', 20, total: 300));
      final moved = costs.withSupplies(after);
      expect(moved.currentOf(_choc), closeTo(3.40, 1e-9));
      expect(moved.costOf(_choc, '2026-12-19'), closeTo(2.40, 1e-9));
      expect(moved.costOf(_choc, '2026-12-20'), closeTo(3.40, 1e-9));
    });

    test('gas, luz y merma de la tanda cuentan en el costo', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()]);
      expect(_recipe(b, extra: 6).perPieceOn(b), closeTo(3.0, 1e-9));
    });

    test('un costo a mano no se mueve con las compras', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()], purchases: [_buy('harina', 20, total: 300)]);
      final fixed = CostBook(
        items: {
          _choc: const ItemCost(id: _choc, name: 'Chocolatín').withCost(9, today: _hoy, recipe: _recipe(b)),
        },
        supplies: b,
      );
      expect(fixed.currentOf(_choc), 9);
      expect(fixed[_choc]!.live, isFalse);
      // Pero la receta sí sirve para el inventario.
      expect(fixed[_choc]!.recipe!.usePerPiece['harina'], closeTo(100, 1e-9));
    });

    test('se guarda y se lee igual, y sin catálogo usa el costo guardado', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()]);
      final c = _costs(b)[_choc]!;
      final again = ItemCost.fromMap(_choc, c.toMap());
      expect(again.live, isTrue);
      expect(again.recipe!.sameAs(c.recipe!), isTrue);
      final alone = CostBook(items: {_choc: again});
      expect(alone.currentOf(_choc), closeTo(2.40, 1e-9));
    });

    test('cambiar la receta cuenta desde hoy; con "para todo", siempre', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()]);
      final c = _costs(b)[_choc]!;
      final r = _recipe(b, harina: 2);
      final next = c.withCost(r.perPieceOn(b)!, today: _hoy, recipe: r, follow: true);
      expect(next.costOn('2026-12-20', b), closeTo(2.40, 1e-9));
      expect(next.costOn(_hoy, b), closeTo(4.40, 1e-9));
      final all = c.withCost(r.perPieceOn(b)!, today: _hoy, recipe: r, follow: true, everything: true);
      expect(all.costOn('2026-12-01', b), closeTo(4.40, 1e-9));
      // Guardar sin cambiar nada no agrega renglones.
      expect(c.withCost(2.40, today: _hoy, recipe: c.recipe, follow: true).history, hasLength(1));
    });

    test('la ganancia de Ventas usa el precio que tenía cada día', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()], purchases: [_buy('harina', 16, total: 300)]);
      final p = ProfitStats.compute(
        period: SalesPeriod.containing(SalesRange.semana, DateTime(2026, 12, 16)),
        orders: [_o('2026-12-15'), _o('2026-12-17')],
        costs: _costs(SupplyBook(supplies: [_harina(), _bolsas()])).withSupplies(b),
      );
      expect(p.ingredients, closeTo(24 + 34, 1e-6));
    });

    test('una receta suelta no hace que Ventas crea que ya hay costos', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()]);
      final id = '${looseRecipePrefix}concha';
      final c = CostBook(
        items: {
          id: ItemCost(id: id, name: 'Concha').withCost(2.4, today: _hoy, recipe: _recipe(b), follow: true),
        },
      );
      expect(c.isEmpty, isTrue);
      expect(c.looseRecipes.single.name, 'Concha');
    });
  });

  group('inventario', () {
    final counted = [_harina(count: _count(10000, day: 18)), _bolsas(count: _count(100, day: 18))];

    test('conteo + compras de después − lo entregado', () {
      final b = SupplyBook(supplies: counted, purchases: [_buy('harina', 10, packs: 5), _buy('harina', 19)]);
      final s = _inv(b, orders: [_o('2026-12-19'), _o('2026-12-20', qty: 5)])['harina']!;
      expect(s.bought, 10000);
      expect(s.used, closeTo(1500, 1e-6));
      expect(s.left, closeTo(18500, 1e-6));
      expect(s.usedBy[_choc], closeTo(1500, 1e-6));
    });

    test('cada pan baja una sola vez: pendiente aparta, entregado baja, cancelado nada', () {
      final b = SupplyBook(supplies: counted);
      SupplyStock harina(OrderStatus st) => _inv(b, orders: [_o('2026-12-22', status: st)])['harina']!;
      for (final st in [OrderStatus.recibido, OrderStatus.confirmado, OrderStatus.enCamino]) {
        expect(harina(st).left, 10000);
        expect(harina(st).pending, closeTo(1000, 1e-6));
      }
      expect(harina(OrderStatus.entregado).left, closeTo(9000, 1e-6));
      expect(harina(OrderStatus.entregado).pending, 0);
      expect(harina(OrderStatus.cancelado).left, 10000);
      expect(harina(OrderStatus.cancelado).pending, 0);
    });

    test('mercadito: baja con cada venta (y regalo), no con lo que llevas', () {
      final b = SupplyBook(supplies: counted);
      const m = Market(
        id: 'm',
        date: _hoy,
        items: [MarketItem(productId: _choc, name: 'Chocolatín', price: 35, qty: 30)],
      );
      final s = _inv(
        b,
        open: m,
        sales: [
          _sale(_hoy, 4),
          _sale(_hoy, 1, gift: marketGift),
          _sale(_hoy, 9, cancelled: true),
        ],
      )['harina']!;
      expect(s.used, closeTo(500, 1e-6));
      expect(s.pending, closeTo(2500, 1e-6));
      expect(marketLeftovers(m, [_sale(_hoy, 4), _sale(_hoy, 5, market: 'otro')]), {_choc: 26});
    });

    test('lo que ya estaba horneado al contar no se vuelve a restar', () {
      // Contó el 20 en la noche, con el pan del 21 ya horneado.
      final b = SupplyBook(
        supplies: [
          _harina(count: _count(5000, day: 20, hour: 21, baked: _hoy)),
          _bolsas(count: _count(50, day: 20, hour: 21)),
        ],
      );
      final inv = _inv(
        b,
        orders: [
          _o(_hoy),
          _o('2026-12-22', status: OrderStatus.confirmado),
        ],
      );
      expect(inv['harina']!.left, 5000);
      expect(inv['harina']!.pending, closeTo(1000, 1e-6));
      // Las bolsas se contaron sin decir eso: sí bajan con lo del 21.
      expect(inv['bolsas']!.left, closeTo(40, 1e-6));
    });

    test('el segundo reparto del día cuenta en su fecha', () {
      final b = SupplyBook(supplies: counted);
      expect(_inv(b, orders: [_o('2026-12-18-2')])['harina']!.used, 0);
      expect(_inv(b, orders: [_o('2026-12-19-2')])['harina']!.used, closeTo(1000, 1e-6));
    });

    test('compra del mismo día: solo si se anotó después de contar', () {
      final b = SupplyBook(
        supplies: [
          _harina(count: _count(1000, hour: 11)),
          _bolsas(),
        ],
        purchases: [_buy('harina', 21, hour: 9), _buy('harina', 21, hour: 13, size: 500)],
      );
      expect(_inv(b)['harina']!.left, 1500);
    });

    test('pan que no se vendió también baja', () {
      final b = SupplyBook(supplies: counted);
      const w = Waste(
        id: 'w',
        date: '2026-12-20',
        pieces: {_choc: 3},
        names: {_choc: 'Chocolatín'},
        marketId: 'm',
      );
      expect(_inv(b, waste: [w])['harina']!.used, closeTo(300, 1e-6));
      final again = Waste.fromMap('w', w.toMap());
      expect(again.pieces, {_choc: 3});
      expect(again.marketId, 'm');
    });

    test('avisa lo que hay que comprar, lo más urgente primero', () {
      final b = SupplyBook(
        supplies: [
          _harina(count: _count(1500, day: 20), minimum: 2000),
          _bolsas(count: _count(5, day: 20)),
        ],
      );
      expect(_inv(b)['harina']!.status, SupplyStatus.poco);
      final inv = _inv(b, orders: [_o('2026-12-22', status: OrderStatus.recibido)]);
      expect(inv['bolsas']!.status, SupplyStatus.noAlcanza);
      expect(inv['bolsas']!.short, closeTo(5, 1e-6));
      expect(inv.toBuy.map((s) => s.supply.id), ['bolsas', 'harina']);
      final none = _inv(b, orders: [_o(_hoy)]);
      expect(none['bolsas']!.status, SupplyStatus.seAcabo);
      expect(none['bolsas']!.shown, 0);
      expect(none['bolsas']!.left, closeTo(-5, 1e-6));
    });

    test('sin contar no inventa cantidades', () {
      final b = SupplyBook(supplies: [_harina(), _bolsas()], purchases: [_buy('harina', 20)]);
      final inv = _inv(b, orders: [_o('2026-12-20')]);
      expect(inv['harina']!.left, isNull);
      expect(inv['harina']!.status, SupplyStatus.sinContar);
      expect(inv.value, 0);
      expect(inv.enoughFor(_recipe(b)), isNull);
    });

    test('pan sin receta: se avisa', () {
      final inv = _inv(
        SupplyBook(supplies: counted),
        orders: [_o('2026-12-20', product: _dona, qty: 4)],
      );
      expect(inv.withoutRecipe, {'Dona': 4});
    });

    test('para cuántas piezas alcanza y qué se acaba primero', () {
      final b = SupplyBook(
        supplies: [
          _harina(count: _count(2550)),
          _bolsas(count: _count(100)),
        ],
      );
      final e = _inv(b).enoughFor(_recipe(b))!;
      expect(e.pieces, 25);
      expect(e.limit.id, 'harina');
    });

    test('desde qué día hay que leer, y los días que ya pueden estar horneados', () {
      final b = SupplyBook(
        supplies: [
          _harina(count: _count(1, day: 12)),
          _bolsas(count: _count(1, day: 19)),
        ],
      );
      expect(Inventory.readFrom(b, _now), '2026-12-12');
      expect(Inventory.readFrom(SupplyBook.empty, _now), _hoy);
      expect(
        bakeAheadDays([
          for (final d in ['2026-12-21', '2026-12-23', '2026-12-22-2', '2026-12-30'])
            _o(d, status: OrderStatus.confirmado),
          _o('2026-12-24', status: OrderStatus.cancelado),
        ], _now),
        ['2026-12-22', '2026-12-23'],
      );
    });
  });

  group('traer datos de la hoja', () {
    const text = '''
Aquí van tus datos:
{"panaderoso":"insumos-1",
 "insumos":[
  {"nombre":"Harina","categoria":"Harinas","unidad":"g","presentacion":"Bulto 10 kg","contenido":10000,"precio":200},
  {"nombre":"Bolsas","categoria":"Empaque","unidad":"pza","presentacion":"Paquete 100","contenido":100,"precio":40}],
 "compras":[
  {"insumo":"Harina","fecha":"2026-11-02","cantidad":2,"contenido":10000,"total":500,"tienda":"Súper"},
  {"insumo":"Harina","fecha":"2026-11-02","cantidad":2,"contenido":10000,"total":500}],
 "recetas":[
  {"nombre":"Croissant Pizza","piezas":10,"otros":5,"insumos":[
    {"insumo":"Harina","usa":1,"unidad":"kg"},{"insumo":"Bolsas","usa":10,"unidad":"pza"}]}]}
''';

    test('lee insumos, compras y recetas', () {
      final d = SupplyImport.parse(text);
      expect(d.supplies.map((s) => s.id), ['harina', 'bolsas']);
      expect(d.purchases, hasLength(2));
      expect(d.purchases.map((p) => p.id).toSet(), hasLength(2));
      final book = d.mergedWith(SupplyBook.empty);
      // $25 de harina + $4 de bolsas + $5 = $34 ÷ 10.
      expect(d.recipes.single.recipe.perPieceOn(book), closeTo(3.4, 1e-9));
    });

    test('pegarlo dos veces no duplica ni toca lo que ya está', () {
      final d = SupplyImport.parse(text);
      final mine = SupplyBook(
        supplies: [_harina(count: _count(3000))],
        purchases: d.purchases,
      );
      expect(d.newSupplies(mine).map((s) => s.id), ['bolsas']);
      expect(d.newPurchases(mine), isEmpty);
      expect(d.mergedWith(mine)['harina']!.count!.qty, 3000);
      expect(d.mergedWith(mine).purchases, hasLength(2));
    });

    test('un pan que ya tenía costo: lo vendido se queda como estaba', () {
      final d = SupplyImport.parse(text);
      final book = d.mergedWith(SupplyBook.empty);
      final c = importedCost(
        d.recipes.single,
        id: 'pizza',
        name: 'Croissant de pizza',
        book: book,
        current: const ItemCost(
          id: 'pizza',
          name: 'Croissant de pizza',
          history: [CostEntry('2026-12-05', 12)],
        ),
        today: _hoy,
      );
      expect(c.costOn('2026-12-10', book), 12);
      expect(c.costOn(_hoy, book), closeTo(3.4, 1e-9));
    });

    test('mensajes claros si el texto no sirve', () {
      expect(() => SupplyImport.parse('hola'), throwsFormatException);
      expect(() => SupplyImport.parse(text.substring(0, 300)), throwsFormatException);
      expect(() => SupplyImport.parse('{"a":1}'), throwsFormatException);
      expect(
        () => SupplyImport.parse(text.replaceFirst('"insumo":"Bolsas"', '"insumo":"Cajas"')),
        throwsA(isA<FormatException>().having((e) => e.message, 'mensaje', contains('Cajas'))),
      );
    });

    test('adivina de qué pan es cada receta', () {
      const products = [
        Product(id: 'c', name: 'Chocolatín', price: 0),
        Product(id: 'jq', name: 'Croissant de Jamón y Queso', price: 0),
        Product(id: 'p', name: 'Croissant de pizza', price: 0),
        Product(id: 'd', name: 'Donas', price: 0),
      ];
      expect(guessProduct('Chocolatín', products), 'c');
      expect(guessProduct('Croissant jamón y queso', products), 'jq');
      expect(guessProduct('Croissant Pizza', products), 'p');
      expect(guessProduct('Donas glaseadas', products), 'd');
      expect(guessProduct('Concha', products), isNull);
      expect(guessProduct('Croissant Pizza', products, taken: {'p'}), isNull);
    });
  });

  group('pantallas', () {
    final supplies = [
      _harina(count: _count(12000, day: 20)),
      _bolsas(count: _count(5, day: 20)),
      const Supply(id: 'sal', name: 'Sal de mar en grano con un nombre muy largo', packSize: 1000),
    ];
    final book = SupplyBook(
      supplies: supplies,
      purchases: [_buy('harina', 2, total: 200), _buy('harina', 19, total: 250)],
    );
    const products = [
      Product(id: _choc, name: 'Chocolatín', price: 35),
      Product(id: _dona, name: 'Dona', price: 20),
    ];
    final orders = [_o('2026-12-22', status: OrderStatus.confirmado), _o(_hoy, qty: 2)];

    Future<void> pump(WidgetTester t, Widget body, {double width = 320}) async {
      t.view.physicalSize = Size(width * 3, 2600 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildPanTheme(),
          home: Scaffold(body: body),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    Widget body(SupplyTab tab, {SupplyBook? b, Object? error}) => SuppliesBody(
      tab: tab,
      onTab: (_) {},
      data: SupplyData(book: b ?? book, costs: _costs(b ?? book), error: error),
      products: products,
      orders: orders,
      now: _now,
    );

    testWidgets('inventario: lo que hay, lo que falta y el detalle', (t) async {
      await pump(t, body(SupplyTab.inventario));
      expect(find.text('Por comprar'), findsOneWidget);
      expect(find.text('Faltan 7 pzas'), findsNWidgets(2));
      expect(find.text('11.8 kg'), findsOneWidget);
      expect(find.text('Sin contar'), findsOneWidget);
      await t.tap(find.text('Harina'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Se fue en pan'), findsOneWidget);
      expect(find.text('Chocolatín: 200 g'), findsOneWidget);
      expect(find.textContaining('▲ 25%'), findsOneWidget);
      expect(find.text('Lo que falta entregar ocupa'), findsOneWidget);
    });

    testWidgets('inventario vacío, y sin permisos publicados', (t) async {
      // El oso de la pantalla vacía flota sin parar: sin animaciones se queda quieto.
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final empty = SupplyBook.empty;
      Widget page(Object? error) => SuppliesBody(
        tab: SupplyTab.inventario,
        onTab: (_) {},
        data: SupplyData(book: empty, costs: const CostBook(), error: error),
        now: _now,
      );
      await pump(t, page(null));
      expect(find.text('Traer datos de mi hoja'), findsOneWidget);
      await pump(t, page('permission-denied'));
      expect(find.textContaining('Falta publicar los permisos'), findsOneWidget);
    });

    testWidgets('recetario: se abre la receta y se multiplica por tandas', (t) async {
      await pump(t, body(SupplyTab.recetario));
      expect(find.text(r'Cuesta $2.90'), findsOneWidget);
      await t.tap(find.text('Chocolatín'));
      await t.pumpAndSettle();
      expect(find.text('Para 10 piezas'), findsOneWidget);
      expect(find.text('1 kg'), findsOneWidget);
      expect(find.textContaining('te alcanza para 3 piezas'), findsOneWidget);
      await t.tap(find.text('×3'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Para 30 piezas'), findsOneWidget);
      expect(find.text('3 kg'), findsOneWidget);
      expect(find.text(r'$87'), findsOneWidget);
    });

    testWidgets('compras: por mes, con lo que subió', (t) async {
      await pump(t, body(SupplyTab.compras));
      expect(find.text('Diciembre 2026'), findsOneWidget);
      expect(find.text('▲ 25%'), findsOneWidget);
      expect(find.text(r'$450'), findsOneWidget);
    });

    testWidgets('anotar compra: dice cómo queda el costo de cada pan', (t) async {
      await pump(t, PurchaseEditor(book: book, costs: _costs(book), supply: book['harina'], now: _now));
      final fields = find.byType(TextField);
      // 0 = cuántos, 1 = cada uno trae, 2 = cuánto pagaste.
      await t.enterText(fields.at(0), '2');
      await t.enterText(fields.at(2), '600');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.textContaining('+20 kg a tu inventario'), findsOneWidget);
      expect(find.textContaining(r'Cada uno a $300 (antes $250, ▲ 20%)'), findsOneWidget);
      expect(find.textContaining(r'Chocolatín: de $2.90 a $3.40'), findsOneWidget);
      // Un insumo sin contar pregunta cuánto quedaba.
      expect(find.text('¿Cuánto te quedaba?'), findsNothing);
      await pump(
        t,
        PurchaseEditor(key: UniqueKey(), book: book, costs: _costs(book), supply: book['sal'], now: _now),
      );
      expect(find.text('¿Cuánto te quedaba?'), findsOneWidget);
    });

    testWidgets('tocar una cajita con número lo selecciona: 2 sobre 1 da 2, no 12', (t) async {
      final c = TextEditingController(text: '1');
      addTearDown(c.dispose);
      await pump(t, NumberField(controller: c));
      await t.tap(find.byType(NumberField));
      await t.pumpAndSettle();
      expect(c.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
    });

    testWidgets('cambiar receta: el costo sale solo; a mano, se avisa', (t) async {
      await pump(t, CostEditor(id: _choc, name: 'Chocolatín', price: 35, costs: _costs(book), now: _now));
      final fields = find.byType(TextField);
      // 0 = costo, 1 = piezas, 2 = harina, 3 = bolsas, 4 = gas, luz y merma.
      expect(t.widget<TextField>(fields.at(0)).controller!.text, '2.90');
      await t.enterText(fields.at(2), '2');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(t.widget<TextField>(fields.at(0)).controller!.text, '5.40');
      expect(find.text('¿Desde cuándo cuenta?'), findsOneWidget);
      await t.enterText(fields.at(0), '9');
      await t.pumpAndSettle();
      expect(find.textContaining('tus compras ya no lo mueven'), findsOneWidget);
      await t.tap(find.text('Usar el de la receta'));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(fields.at(0)).controller!.text, '5.40');
    });

    testWidgets('receta de la calculadora vieja: sus insumos se pasan al catálogo', (t) async {
      const old = CostBook(
        items: {
          _dona: ItemCost(
            id: _dona,
            name: 'Dona',
            history: [CostEntry('2026-12-05', 1.5)],
            recipe: Recipe(
              pieces: 20,
              ingredients: [
                Ingredient(name: 'Mantequilla', buyPrice: 180, useQty: 100),
                Ingredient(name: 'Harina', buyQty: 1, buyPrice: 24, useQty: 500),
              ],
            ),
          ),
        },
      );
      await pump(t, CostEditor(id: _dona, name: 'Dona', price: 20, costs: old.withSupplies(book), now: _now));
      expect(find.textContaining('se agrega a tus insumos'), findsOneWidget);
      expect(find.text(r'= $18'), findsOneWidget);
      // La harina ya está en el catálogo: usa el precio de la última compra.
      expect(find.text(r'= $12.50'), findsOneWidget);
    });

    testWidgets('contar: con pan para mañana hay que decir si ya se horneó', (t) async {
      final inv = _inv(book, orders: orders);
      await pump(t, SupplyCountPage(inventory: inv, ahead: const ['2026-12-22'], now: _now));
      await t.enterText(find.byType(TextField).first, '5');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Dime si ya horneaste'), findsOneWidget);
      await t.tap(find.text('Sí, hasta lo del martes 22 de diciembre'));
      await t.pumpAndSettle();
      expect(find.text('Guardar conteo (1)'), findsOneWidget);
    });

    testWidgets('traer la hoja: revisa de qué pan es cada receta', (t) async {
      await pump(t, SupplyImportPage(book: SupplyBook.empty, costs: const CostBook(), products: products));
      await t.enterText(
        find.byType(TextField),
        '{"panaderoso":"insumos-1","insumos":[{"nombre":"Harina","unidad":"g","contenido":1000,"precio":20}],'
        '"compras":[],"recetas":['
        '{"nombre":"Donas glaseadas","piezas":10,"insumos":[{"insumo":"Harina","usa":500,"unidad":"g"}]},'
        '{"nombre":"Concha","piezas":1,"insumos":[{"insumo":"Harina","usa":50,"unidad":"g"}]}]}',
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Revisar'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Encontré 1 insumos, 0 compras y 2 recetas.'), findsOneWidget);
      expect(find.text('Es Dona'), findsOneWidget);
      expect(find.text('Guardar aparte'), findsOneWidget);
      expect(find.text('Guardar en mi app'), findsOneWidget);
    });

    testWidgets('Ventas: tarjeta de insumos con lo que falta', (t) async {
      final inv = _inv(book, orders: orders);
      Widget sales(Inventory? i) => SalesBody(
        period: SalesPeriod.containing(SalesRange.semana, _now),
        orders: orders,
        costs: _costs(book),
        inventory: i,
        now: _now,
      );
      await pump(t, sales(inv));
      expect(find.text('Tus insumos'), findsOneWidget);
      expect(find.text('Faltan 7 pzas'), findsOneWidget);
      await pump(t, sales(_inv(SupplyBook.empty, costs: const CostBook())));
      expect(find.text('Lleva aquí tus insumos'), findsOneWidget);
      await pump(t, sales(null));
      expect(find.text('Tus insumos'), findsNothing);
    });
  });
}
