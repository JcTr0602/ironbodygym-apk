// 1.50 S2-4 (A10-26·n): un resultado que ya no corresponde a
// la persona actual se descarta y se recarga para ella.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·n · guarda de persona/token en _cargar de Auditoría por persona',
      () {
    final src = File('lib/ui/auditoria_persona.dart').readAsStringSync();
    expect(src.contains('_tokenCargaPersona'), isTrue);
    expect(src.contains('_persona?.id != idPersona'), isTrue);
    expect(src.contains('unawaited(_cargar());'), isTrue);
  });
}
