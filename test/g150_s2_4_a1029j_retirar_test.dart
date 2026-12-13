// 1.50 S2-4 (A10-29·j): «retirado/encolado» solo tras queueOp
// correcto en ambos editores; el catch distingue el fallo
// previo (se mantiene, con reintento) del posterior.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-29·j · bandera encolada en _retirar de Guía y GymPedia', () {
    for (final f in ['lib/ui/guia_editor.dart', 'lib/ui/gympedia_editor.dart']) {
      final src = File(f).readAsStringSync();
      final i = src.indexOf('Future<void> _retirar()');
      final tramo = src.substring(i, i + 3200);
      expect(tramo.contains('var encolada = false;'), isTrue, reason: f);
      expect(tramo.contains('encolada = true;'), isTrue, reason: f);
      expect(tramo.contains('if (encolada)'), isTrue, reason: f);
    }
  });
}
