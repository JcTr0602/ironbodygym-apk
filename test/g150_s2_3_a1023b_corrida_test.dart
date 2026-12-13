// 1.50 S2-3 (A10-23·b): en cerrarCorrida, la rama de >3
// visibles filtra por tocados ANTES del take(2), como la
// rama de hasta 3.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-23·b · filtro por tocados antes del take(2)', () {
    final src = File('lib/avisos_actividad.dart').readAsStringSync();
    final ini = src.indexOf('Future<void> cerrarCorrida');
    final cuerpo = src.substring(ini);
    final iFiltro = cuerpo.indexOf('tocados.contains(v.clave)).toList()');
    final iTake = cuerpo.indexOf('tocadosV.take(2)');
    expect(iFiltro, greaterThanOrEqualTo(0));
    expect(iTake, greaterThan(iFiltro));
    expect(cuerpo.contains('visibles.take(2)'), isFalse);
  });
}
