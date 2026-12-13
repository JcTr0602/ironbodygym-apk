// 1.50 B7-09: un solo lenguaje para «no hay nada».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Centro y Detalle usan EstadoVacio de sección', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains("titulo: _lecturasFallidas > 0"));
    expect(s, contains("textoAccion: 'Revisar de nuevo'"));
    expect(s, contains('Esta corrida no dejó desglose'));
    expect(s, isNot(contains('TextButton.icon(')));
  });

  test('la sección de tablas de Salud no desaparece en vacío', () {
    final s = File('lib/ui/salud_sync_screen.dart').readAsStringSync();
    expect(s, contains('if (d.tablas.isEmpty)'));
    expect(s, contains("'Estado de las tablas'"));
    expect(s, contains('Sin tablas que enseñar: el manifiesto'));
  });
}
