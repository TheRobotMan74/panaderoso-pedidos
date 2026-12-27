import 'dart:io';

/// Android: un archivito en la carpeta privada de la app (la de temporales,
/// que Flutter pone dentro de la app). Si Android la limpia, solo se pierde
/// qué estaba plegado.
///
/// iPhone: en "Application Support" de la app, porque la de temporales sí la vacía seguido.
class FoldStore {
  FoldStore._();

  static final _dir = Platform.isIOS
      ? Directory('${Directory.systemTemp.parent.path}/Library/Application Support')
      : Directory.systemTemp;

  static File _file(String name) => File('${_dir.path}/$name.json');

  /// [name]: qué archivito (por defecto el de las tarjetas plegadas).
  static Future<String?> read({String name = 'panaderoso_plegados'}) async {
    final f = _file(name);
    return await f.exists() ? f.readAsString() : null;
  }

  static Future<void> write(String data, {String name = 'panaderoso_plegados'}) async {
    final f = _file(name);
    final tmp = File('${f.path}.tmp');
    if (Platform.isIOS) await _dir.create(recursive: true);
    await tmp.writeAsString(data, flush: true);
    await tmp.rename(f.path);
  }
}
