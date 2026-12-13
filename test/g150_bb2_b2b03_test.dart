// 1.50 B2b-03: fuera el héroe «Cobrado en [mes]»; la
// cifra vive solo en la cabecera del grupo del mes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la tarjeta ya no pinta el héroe grafito del mes', () {
    final s = File('lib/ui/ficha_secciones.dart').readAsStringSync();
    expect(s, isNot(contains("'Cobrado en ")));
    expect(s, isNot(contains('final grupoMes =')));
    // La cifra sigue viviendo en la cabecera del grupo.
    expect(s, contains('textoResumenMesFicha('));
  });
}
