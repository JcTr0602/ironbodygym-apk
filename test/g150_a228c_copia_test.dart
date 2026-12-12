// 1.50 · A2-28·C — rotación de copias automáticas: un
// temporal '.tmp-copia' no cuenta como copia (no expulsa a
// una buena); y contratos de temporal único + guarda de
// reentrada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/copia_automatica.dart';

void main() {
  test('el temporal en curso no entra en la rotación', () {
    final nombres = [
      'ironbody-auto-20261201-100000.db',
      'ironbody-auto-20261202-100000.db',
      'ironbody-auto-20261203-100000.db',
      'ironbody-auto-20261204-100000.db',
      // Temporal de la copia en curso: casa con el prefijo.
      'ironbody-auto-20261205-100000.db.tmp-copia-123',
    ];
    // 4 copias reales = las que se conservan: nada que borrar.
    expect(copiasAutoParaBorrar(nombres), isEmpty);
  });

  test('con 5 copias reales sobra la más vieja', () {
    final nombres = [
      'ironbody-auto-20261201-100000.db',
      'ironbody-auto-20261202-100000.db',
      'ironbody-auto-20261203-100000.db',
      'ironbody-auto-20261204-100000.db',
      'ironbody-auto-20261205-100000.db',
      'ironbody-auto-20261206-100000.db.tmp-copia-9',
    ];
    expect(copiasAutoParaBorrar(nombres),
        ['ironbody-auto-20261201-100000.db']);
  });

  test('contratos: temporal único y guarda de reentrada', () {
    final seg = File('lib/copia_seguridad.dart').readAsStringSync();
    expect(seg, contains('.tmp-copia-\${DateTime.now()'));
    final aut = File('lib/copia_automatica.dart').readAsStringSync();
    expect(aut, contains('_copiaAutoEnCurso'));
    expect(aut, contains("endsWith('.db')"));
  });
}
