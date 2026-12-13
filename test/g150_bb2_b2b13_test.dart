// 1.50 B2b-13: el aviso sin conexión de Progreso es un
// AvisoEstado con icono y «Reintentar» → _cargar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AvisoEstado con reintento en vez de Text suelto', () {
    final s = File('lib/ui/pestana_progreso.dart').readAsStringSync();
    final i = s.indexOf('AvisoEstado(');
    final tramo = s.substring(i, i + 700);
    expect(tramo, contains('Icons.cloud_off_rounded'));
    expect(tramo, contains('onPressed: _cargar,'));
    expect(tramo, contains("const Text('Reintentar')"));
    // El texto vive una sola vez y dentro del AvisoEstado.
    expect('Sin conexión: datos guardados'.allMatches(s).length, 1);
  });
}
