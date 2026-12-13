// 1.50 (A4A-22): la híbrida distingue la parada del
// usuario (cancelada → ofrecida, sin delegar) del
// aborto del vigilante (pausada/cancelada tras su
// orden → error zombi, no pausa de usuario).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4A-22 · caso cancelada propio y marca de vigilante', () {
    final src =
        File('lib/actualizador_descarga_hibrida.dart').readAsStringSync();
    expect(src.contains("case 'cancelada':"), isTrue);
    expect(src.contains('_abortoPorVigilante'), isTrue);
    expect(src.contains("detalle: 'zombi_nativa'"), isTrue);
    expect(src.contains('cancelada: true'), isTrue);
  });
}
