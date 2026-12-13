// 1.50 S2-3 (A10-04·a): el ancla se persiste por evaluación en
// UNA sola escritura transaccional (setMetas), sin ventana sin
// persistir y sin pareja partida.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-04·a · pareja del ancla en una escritura', () {
    final bloqueo = File('lib/acceso_bloqueo.dart').readAsStringSync();
    expect(bloqueo.contains('db.setMetas({'), isTrue);
    expect(bloqueo.contains('_kAnclaServer:'), isTrue);
    expect(bloqueo.contains('_kAnclaPared:'), isTrue);
    final db = File('lib/localdb.dart').readAsStringSync();
    expect(db.contains('Future<void> setMetas('), isTrue);
    expect(db.contains('await d.transaction((txn) async'), isTrue);
  });
}
