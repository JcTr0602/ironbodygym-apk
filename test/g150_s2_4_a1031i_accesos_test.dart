// 1.50 S2-4 (A10-31·i): la campaña exige la comprobación de
// accesos antes de enviar, con tiempo límite y reintento.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-31·i · verificación exigida con timeout en campaña WA', () {
    final src = File('lib/ui/campana_wa.dart').readAsStringSync();
    expect(src.contains('_asegurarAccesosVerificados'), isTrue);
    expect(src.contains('.timeout(const Duration(seconds: 15))'), isTrue);
    expect(src.contains('la campaña no se envía'), isTrue);
    // La carga tras el pintado también corta y libera el flag.
    final i = src.indexOf('Future<void> _cargarAccesosDetras()');
    final tramo = src.substring(i, i + 1500);
    expect(tramo.contains('finally'), isTrue);
    expect(tramo.contains('_cargandoAccesos = false'), isTrue);
  });
}
