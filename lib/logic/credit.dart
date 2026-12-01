import 'dart:math' as math;

/// Saldo a favor: dinero del cliente que ya tiene la panadería (por ejemplo,
/// transfirió dos veces). Lo pone el dueño en Clientes y se descuenta solo en el
/// siguiente pedido; si sobra, se queda para después. Lo guarda y lo mueve solo el
/// servidor (functions/index.js → ajustarSaldo, hacerPedido), en saldos/{uid}.

/// Qué pasó con el saldo.
enum CreditKind {
  /// El dueño se lo puso.
  added,

  /// El dueño se lo quitó (por ejemplo, ya se lo regresó por transferencia).
  removed,

  /// Se usó en un pedido.
  used,

  /// Regresó porque el pedido se canceló (o se borró sin entregar, o bajó el envío).
  returned,
}

CreditKind creditKindFrom(String? s) => switch (s) {
      'quitado' => CreditKind.removed,
      'usado' => CreditKind.used,
      'devuelto' => CreditKind.returned,
      _ => CreditKind.added,
    };

/// Un movimiento del saldo, con cómo quedó después.
class CreditMove {
  final CreditKind kind;

  /// Con signo: positivo entra, negativo sale.
  final double amount;

  /// Saldo después de este movimiento.
  final double balance;

  /// Motivo que escribió el dueño (o "Pedido cancelado", etc.).
  final String note;

  /// Pedido en el que se usó o del que regresó.
  final String? orderId;

  /// Día de entrega de ese pedido.
  final String? day;
  final DateTime? at;

  const CreditMove({
    required this.kind,
    required this.amount,
    required this.balance,
    this.note = '',
    this.orderId,
    this.day,
    this.at,
  });

  factory CreditMove.fromMap(Map<String, dynamic> m) => CreditMove(
        kind: creditKindFrom(m['tipo'] as String?),
        amount: (m['monto'] as num?)?.toDouble() ?? 0,
        balance: (m['saldo'] as num?)?.toDouble() ?? 0,
        note: m['nota'] as String? ?? '',
        orderId: m['orderId'] as String?,
        day: m['dia'] as String?,
        at: _date(m['fecha']),
      );
}

DateTime? _date(Object? v) {
  if (v == null) return null;
  if (v is DateTime) return v;
  try {
    return (v as dynamic).toDate() as DateTime;
  } catch (_) {
    return null;
  }
}

/// El saldo a favor de un cliente y todo lo que ha pasado con él (más nuevo al final).
class CustomerCredit {
  final String uid;
  final double balance;
  final List<CreditMove> moves;

  const CustomerCredit({required this.uid, this.balance = 0, this.moves = const []});

  bool get hasBalance => balance >= 0.01;

  /// Más nuevos primero.
  List<CreditMove> get newestFirst => moves.reversed.toList();

  factory CustomerCredit.fromMap(String uid, Map<String, dynamic>? m) => CustomerCredit(
        uid: uid,
        balance: math.max(0, (m?['monto'] as num?)?.toDouble() ?? 0),
        moves: [
          for (final x in (m?['movimientos'] as List? ?? const []))
            if (x is Map) CreditMove.fromMap(Map<String, dynamic>.from(x)),
        ],
      );
}

/// Redondea a centavos.
double cents(double x) => (x * 100).roundToDouble() / 100;

/// Lo que se usa del saldo en un pedido: todo lo que alcance, sin pasarse del total.
/// Igual que saldoAUsar en functions/index.js.
double creditToUse(double balance, double total) => cents(math.max(0, math.min(balance, total)));

/// Tope de lo que se puede poner de una vez (igual que SALDO_MAX en el servidor).
const maxCredit = 20000.0;

/// Lee una cantidad escrita por el dueño ("50", "$50", "12.50", "1,200"). Null si no sirve.
double? parseCreditAmount(String text) {
  final t = text.replaceAll(RegExp(r'[\s$]'), '').replaceAll(',', '');
  final v = double.tryParse(t);
  if (v == null || v.isNaN || v <= 0 || v > maxCredit) return null;
  final c = cents(v);
  return c <= 0 ? null : c;
}

/// Título de un movimiento para el dueño ("Se lo pusiste", "Lo usó en su pedido"...).
String creditMoveTitle(CreditMove m, {bool forCustomer = false}) => switch (m.kind) {
      CreditKind.added => forCustomer ? 'Panaderoso te lo puso' : 'Se lo pusiste',
      CreditKind.removed => forCustomer ? 'Se quitó' : 'Se lo quitaste',
      CreditKind.used => forCustomer ? 'Lo usaste en tu pedido' : 'Lo usó en su pedido',
      CreditKind.returned => forCustomer ? 'Te regresó' : 'Le regresó',
    };

/// Motivos rápidos al poner saldo.
const creditAddReasons = [
  'Transfirió 2 veces',
  'Pagó de más',
  'Faltó pan en su pedido',
];

/// Motivos rápidos al quitar saldo.
const creditRemoveReasons = [
  'Se lo regresé por transferencia',
  'Se lo regresé en efectivo',
  'Me equivoqué',
];
