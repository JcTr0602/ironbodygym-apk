// 1.50 · A2-27·C — la caché del Panel no se lee ni se escribe
// sin telegramId: el apartado compartido «_0» mezclaba las
// cifras de una cuenta con la siguiente (criterio H-B4).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('guardar y restaurar salen sin tocar prefs si tid es null',
      () {
    final src = File('lib/ui/admin.dart').readAsStringSync();
    for (final firma in ['_guardarCachePanel()', '_restaurarCachePanel()']) {
      final i = src.indexOf('Future<void> $firma');
      expect(i, greaterThanOrEqualTo(0));
      final cuerpo = src.substring(i, i + 700);
      final guarda = cuerpo.indexOf('if (tid == null) return;');
      final prefs = cuerpo.indexOf('SharedPreferences.getInstance()');
      expect(guarda, greaterThanOrEqualTo(0),
          reason: '$firma debe salir sin sesión');
      expect(guarda, lessThan(prefs),
          reason: '$firma: la guarda va ANTES de tocar prefs');
    }
  });
}
