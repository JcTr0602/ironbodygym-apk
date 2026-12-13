// 1.50 S2-4 (A10-33·i): el deshacer de la campaña solo se
// muestra deshecho tras confirmar la persistencia local.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-33·i · _deshacerUltimoResuelto comprueba _persistir', () {
    final src = File('lib/ui/campana_wa.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _deshacerUltimoResuelto()');
    final tramo = src.substring(i, i + 1900);
    expect(tramo.contains('final ok = await _persistir();'), isTrue);
    expect(tramo.contains("item['estado'] = anterior;"), isTrue);
    expect(tramo.contains('No se pudo guardar el deshacer'), isTrue);
    expect(tramo.contains('await _persistir();\n    _refrescarPrevia();'),
        isFalse);
  });
}
