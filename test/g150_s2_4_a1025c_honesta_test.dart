// 1.50 S2-4 (A10-25·c): en Actividad, visto/guardado se anuncia
// solo tras escribir correctamente; el fallo es discreto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-25·c · persistir devuelve confirmación y el éxito la exige', () {
    final src = File('lib/ui/actividad.dart').readAsStringSync();
    expect(src.contains('Future<bool> _persistirGuardados()'), isTrue);
    expect(src.contains('final persistido = await _persistirGuardados();'),
        isTrue);
    final i = src.indexOf('final persistido = await _persistirGuardados();');
    final tramo = src.substring(i, i + 700);
    expect(tramo.contains("if (persistido)"), isTrue);
    expect(tramo.contains('Filtros «\$nombre» guardados'), isTrue);
    expect(src.contains('marcar_leidas_no_persistio'), isTrue);
  });
}
