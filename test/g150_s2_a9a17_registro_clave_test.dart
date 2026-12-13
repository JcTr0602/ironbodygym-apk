// 1.50 A9a-17: registro de info pública por clave, lectura dual.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('lectura dual y escritura solo por clave', () {
    final s = File('lib/invitados.dart').readAsStringSync();
    expect(s, contains("_prefijoRegistroInfoPublicaV2"));
    expect(s, contains('metasCrudasConPrefijo'));
    final i = s.indexOf('Future<void> _registrarPublicadaInfoPublica');
    final cuerpo = s.substring(i, i + 600);
    // La escritura nueva va por clave, no reescribe el blob v1.
    expect(cuerpo, contains(r"'$_prefijoRegistroInfoPublicaV2$clave'"));
    expect(cuerpo, isNot(contains('_metaRegistroInfoPublica,')));
    // La lectura compone legado + por-clave, con por-clave encima.
    final j = s.indexOf('Future<Map<String, String>> _registroInfoPublica');
    final lectura = s.substring(j, j + 1200);
    expect(lectura, contains('...porClave'));
  });
}
