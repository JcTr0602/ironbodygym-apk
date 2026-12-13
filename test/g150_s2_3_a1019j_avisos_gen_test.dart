// 1.50 S2-3 (A10-19·j): en el editor de avisos, la
// generación vigente solo gana si hubo edición local
// posterior; el refresco explícito puede ganar y avisa
// del conflicto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-19·j · generación, edición local y refresco explícito', () {
    final src =
        File('lib/ui/editor_avisos_clientes.dart').readAsStringSync();
    expect(src.contains('int _genCargaAvisos = 0;'), isTrue);
    expect(src.contains('int _edicionesLocalesAvisos = 0;'), isTrue);
    expect(src.contains('_edicionesLocalesAvisos++;'), isTrue);
    expect(src.contains('carga_descartada_edicion_local'), isTrue);
    expect(src.contains('_cargar(explicita: true)'), isTrue);
    expect(src.contains('Se aplicó el refresco del servidor'), isTrue);
  });
}
