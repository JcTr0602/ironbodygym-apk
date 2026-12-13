// 1.50 B2a-05: el banner «¡Cumpleaños hoy!» es tocable y
// lleva al mismo _regalarMes() del Panel del dueño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('banner de cumpleaños con onTap a _regalarMes', () {
    final s = File('lib/ui/ficha.dart').readAsStringSync();
    final i = s.indexOf('¡Cumpleaños hoy!');
    final tramo = s.substring(i - 1500, i);
    expect(tramo, contains('child: InkWell('));
    expect(tramo, contains('onTap: _regalarMes,'));
  });
}
