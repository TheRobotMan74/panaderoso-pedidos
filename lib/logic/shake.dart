import 'dart:math' as math;

/// Reconoce cuando alguien agita el celular a propósito, con los datos del
/// sensor de movimiento (acelerómetro).
///
/// Cada vez que la mano cambia de dirección hay un "jalón" fuerte. Solo cuenta
/// como agitar si hay varios jalones seguidos en poco tiempo: un tope, dejar el
/// celular en la mesa o caminar no alcanzan.
class ShakeDetector {
  /// Qué tan fuerte debe ser un jalón, en veces la gravedad (1 = celular quieto).
  final double threshold;

  /// Cuántos jalones seguidos hacen falta.
  final int peaks;

  /// En cuánto tiempo (milisegundos) deben caber esos jalones.
  final int windowMs;

  /// Dos jalones más cerca que esto (milisegundos) cuentan como uno.
  final int minGapMs;

  ShakeDetector({this.threshold = 2.0, this.peaks = 4, this.windowMs = 1500, this.minGapMs = 80});

  static const _gravedad = 9.80665;

  final _times = <int>[];
  bool _above = false;

  /// Agrega una lectura: [x], [y], [z] en m/s² (con la gravedad incluida) y
  /// [ms], el momento en milisegundos. Regresa true cuando acaban de agitarlo.
  bool add(double x, double y, double z, int ms) {
    final g = math.sqrt(x * x + y * y + z * z) / _gravedad;
    if (!g.isFinite) return false;
    if (g >= threshold) {
      if (_above) return false;
      _above = true;
      if (_times.isNotEmpty && ms - _times.last < minGapMs) return false;
      _times.add(ms);
      _times.removeWhere((t) => ms - t > windowMs);
      if (_times.length >= peaks) {
        _times.clear();
        return true;
      }
    } else if (g < threshold - 0.3) {
      // Tiene que bajar un poco antes de contar otro jalón (si no, un solo
      // jalón que tiembla cerca del límite contaría varias veces).
      _above = false;
    }
    return false;
  }

  /// Olvida los jalones anteriores (por ejemplo, al volver a la app).
  void reset() {
    _times.clear();
    _above = false;
  }
}
