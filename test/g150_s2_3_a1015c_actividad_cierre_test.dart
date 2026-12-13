// 1.50 S2-3 (A10-15·c): cierre parcial seguro en
// Actividad para no-dueños — si mirrorPorIds falla se
// ocultan los ítems de cliente no resuelto; si también
// falla el filtro por nombre, se oculta el feed.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-15·c · cierre parcial seguro presente', () {
    final src = File('lib/ui/actividad.dart').readAsStringSync();
    expect(src.contains('var espejoPorIdsFallo = false;'), isTrue);
    expect(src.contains('espejoPorIdsFallo = true;'), isTrue);
    expect(src.contains('return id != null && !porId.containsKey(id);'), isTrue);
    expect(src.contains('if (espejoPorIdsFallo && nombresProtegidosFallo)'), isTrue);
    expect(src.contains('lista.clear();'), isTrue);
  });
}
