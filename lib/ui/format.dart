import 'package:intl/intl.dart';

import '../logic/schedule.dart';
import '../models.dart';

final _money = NumberFormat.currency(locale: 'es_MX', symbol: r'$', decimalDigits: 0);

String money(num v) => _money.format(v);

/// "lunes 23 de noviembre"
String dayLabel(String dateKey) => DateFormat("EEEE d 'de' MMMM", 'es_MX').format(parseDateKey(dateKey));

/// "Miércoles 25 de noviembre", y si ese día hay más de un reparto,
/// "Miércoles 25 de noviembre · 7:45 · Acuity".
String dayTitle(String dayId, Iterable<DeliveryDay> days) {
  final tag = repartoTag(dayId, days);
  return capitalize(dayLabel(dayId)) + (tag == null ? '' : ' · $tag');
}

/// "15 nov".
String shortDate(String date) => DateFormat('d MMM', 'es_MX').format(parseDateKey(date)).replaceAll('.', '');

/// "20 nov, 6:00 p. m."
String dateTimeLabel(DateTime d) => DateFormat("d MMM, h:mm a", 'es_MX').format(d);

/// Teléfono como se escribe en México: "8129332077" → "81 2933 2077",
/// "4431234567" → "443 123 4567". Acepta +52, espacios o guiones.
String prettyPhone(String number) {
  var d = number.replaceAll(RegExp(r'\D'), '');
  if (d.length == 12 && d.startsWith('52')) d = d.substring(2);
  if (d.length != 10) return number.trim();
  // Monterrey, CDMX y Guadalajara tienen lada de 2 dígitos; las demás, de 3.
  return const {'81', '55', '33'}.contains(d.substring(0, 2))
      ? '${d.substring(0, 2)} ${d.substring(2, 6)} ${d.substring(6)}'
      : '${d.substring(0, 3)} ${d.substring(3, 6)} ${d.substring(6)}';
}

/// "lunes 23" → "Lunes 23".
String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Parte un nombre largo en renglones cortos para encabezados angostos:
/// "Croissant de Jamón y Queso" → "Croissant\nde Jamón\ny Queso".
/// Junta palabras mientras quepan en [maxChars]; una palabra larga va sola.
/// Una palabrita ("y", "de") no se queda colgando al final del renglón:
/// se pasa al siguiente junto con la palabra que acompaña.
String wrapShort(String text, {int maxChars = 10}) {
  final words = text.trim().split(RegExp(r'\s+'));
  final lines = <String>[];
  var line = '';
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    var fits = line.isEmpty || line.length + 1 + w.length <= maxChars;
    if (fits && line.isNotEmpty && w.length <= 2 && i + 1 < words.length) {
      fits = line.length + 1 + w.length + 1 + words[i + 1].length <= maxChars;
    }
    if (fits) {
      line = line.isEmpty ? w : '$line $w';
    } else {
      lines.add(line);
      line = w;
    }
  }
  if (line.isNotEmpty) lines.add(line);
  return lines.join('\n');
}
