// 1.50 S2-3 (A10-14·g): «Confirmar todo» confirma la
// misma cifra que anuncia el título (solo saldos
// positivos); los negativos van aparte como ajustes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-14·g · botón = título, negativos aparte', () {
    final src = File('lib/ui/admin_secciones.dart').readAsStringSync();
    expect(src.contains('final pendPositivos = pend'), isTrue);
    expect(src.contains('final pendNegativos = pend'), isTrue);
    expect(src.contains("'\${fmtMonto(totalPend)} CUP'"), isTrue);
    expect(src.contains('Ajustes (saldos negativos)'), isTrue);
    expect(src.contains('for (final t in pendPositivos)'), isTrue);
  });
}
