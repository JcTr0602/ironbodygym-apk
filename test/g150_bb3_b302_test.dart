// 1.50 B3-02: el resumen del día de Pago desglosa lo que
// aún no subió y lo que falló al subir (el total ya no
// mezcla estados de sincronización en silencio).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el resumen pinta la línea Por subir / Con error solo si hay', () {
    final s = File('lib/ui/pago.dart').readAsStringSync();
    expect(s, contains('double get _porSubirHoy'));
    expect(s, contains('double get _conErrorHoy'));
    expect(s, contains("if (_porSubirHoy > 0 || _conErrorHoy > 0)"));
    expect(s, contains("'Por subir: "));
    expect(s, contains("'Con error al subir: "));
    // El desglose sale de las ops locales por su estado.
    final tramo = s.substring(s.indexOf('double get _porSubirHoy'),
        s.indexOf('double get _totalHoy'));
    expect(tramo, contains("c.estadoOp != 'error'"));
    expect(tramo, contains("c.estadoOp == 'error'"));
  });
}
