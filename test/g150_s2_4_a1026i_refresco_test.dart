// 1.50 S2-4 (A10-26·i): spinner completo solo en la primera
// carga sin datos; con lista visible, refresco discreto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·i · _cargar distingue primera carga de refresco', () {
    final src = File('lib/ui/bandeja.dart').readAsStringSync();
    expect(src.contains('bool _refrescando = false;'), isTrue);
    expect(src.contains('if (_hayDatos())'), isTrue);
    expect(src.contains('_refrescando = true;'), isTrue);
    // El cuerpo sigue gobernado por _cargando (primera carga).
    expect(src.contains("body: _cargando"), isTrue);
  });
}
