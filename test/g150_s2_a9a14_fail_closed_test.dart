// 1.50 A9a-14: persistencia del lote fail-closed en invitados.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sin persistencia confirmada no se llama a la RPC', () {
    final s = File('lib/invitados.dart').readAsStringSync();
    final i = s.indexOf('Future<bool> _persistirLote()');
    expect(i, greaterThan(0));
    final cuerpo = s.substring(i, i + 700);
    // Reintenta la persistencia antes de rendirse.
    expect(cuerpo, contains('intento < 2'));
    expect(cuerpo, contains('return false'));
    // Y ejecutar corta antes de accionLote si no persistió.
    final j = s.indexOf('if (!await _persistirLote())');
    expect(j, greaterThan(i));
    final k = s.indexOf('svc.accionLote', j);
    expect(k, greaterThan(j));
    expect(s.substring(j, k), contains('la acción NO se envió'));
  });
}
