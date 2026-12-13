// 1.50 S2-4 (A10-26·g): la exención de batería se refresca con
// timeout corto y, ante error o duda, se trata como no exenta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·g · timeout 3 s y fallback a no exento', () {
    final src = File('lib/ui/ajustes.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _refrescarExencionBateria()');
    final tramo = src.substring(i, i + 1100);
    expect(tramo.contains('.timeout(const Duration(seconds: 3))'), isTrue);
    expect(tramo.contains('EstadoExencionBateria.inactiva'), isTrue);
    expect(tramo.contains('catch'), isTrue);
  });
}
