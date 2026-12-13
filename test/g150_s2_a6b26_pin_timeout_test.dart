// 1.50 A6b-26: timeout de PIN/revocación = sin confirmar,
// verificación de solo lectura y reintento solo manual.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ambos flujos tratan el TimeoutException como incierto', () {
    final s = File('lib/ui/ficha_acceso_app.dart').readAsStringSync();
    expect('e is TimeoutException'.allMatches(s).length,
        greaterThanOrEqualTo(2));
    expect(s, contains('Sin confirmar: la generación tardó'));
    expect(s, contains('Sin confirmar: la revocación tardó'));
    // La verificación es de solo lectura: recargar la caché.
    final i = s.indexOf('Sin confirmar: la generación tardó');
    expect(s.substring(i - 500, i), contains('AccesoAppCache.instance.cargar()'));
    // Estado incierto visible en la ficha.
    expect(s, contains('Última acción sin confirmar'));
  });
}
