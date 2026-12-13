// 1.50 S2-3 (A10-17·f): en Listas, la recarga mantiene
// la última lista válida visible con indicador, aplica
// solo la generación vigente y el snack de pausas va
// condicionado a esa generación y a mounted.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-17·f · recarga visible y snack condicionado', () {
    final src = File('lib/ui/listas.dart').readAsStringSync();
    expect(src.contains('bool _recargando = false;'), isTrue);
    expect(src.contains('if (_recargando)'), isTrue);
    expect(
        src.contains('if (!pausadosR.ok && mounted && gen == _cargaGen)'),
        isTrue);
  });
}
