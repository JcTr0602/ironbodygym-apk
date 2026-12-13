// 1.50 S2-4 (A10-25·g): las escrituras de PIN/ajustes van en
// try/catch, con setState protegido y recarga real ante error.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-25·g · helper de fallo y ramas envueltas', () {
    final src = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(src.contains('_trasFalloEscrituraAjustes'), isTrue);
    for (final donde in [
      'editar_texto',
      'editar_campo',
      'quitar_pin',
      'guardar_pin',
      'restablecer',
    ]) {
      expect(src.contains("_trasFalloEscrituraAjustes(e, '$donde')"), isTrue,
          reason: donde);
    }
    // La rama de quitar el PIN ya protege su setState.
    final i = src.indexOf("res.accion == 'quitar'");
    final tramo = src.substring(i, i + 900);
    expect(tramo.contains('if (!mounted) return;'), isTrue);
  });
}
