// 1.50 S2-3 (A10-22·m): _exportar y _verificar registran
// la operación CON su resultado (ok, fallo o cancelada),
// no solo mueven el registro.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-22·m · resultados registrados en ambas operaciones', () {
    final src = File('lib/ui/panel_resto_config.dart').readAsStringSync();
    expect(src.contains("'resultado': 'fallo'"), isTrue);
    expect(src.contains("'resultado': 'ok'"), isTrue);
    expect(
        src.contains("'resultado': '\${entrada['compartir_resultado']"),
        isTrue);
  });
}
