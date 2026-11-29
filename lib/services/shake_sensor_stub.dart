/// Sin sensor: aquí solo se puede tocar 7 veces "Panaderoso".
class ShakeSensor {
  ShakeSensor._();

  static bool get supported => false;

  static Future<bool> start(void Function(double x, double y, double z, int ms) onSample) async => false;

  static void stop([Object? owner]) {}

  static void buzz() {}
}

/// Lo que el oso recuerda en este aparato (por ejemplo, si ya encontraron el secreto).
class BearMemory {
  BearMemory._();
  static final _data = <String, String>{};

  static Future<String?> read(String key) async => _data[key];

  static Future<void> write(String key, String value) async => _data[key] = value;
}
