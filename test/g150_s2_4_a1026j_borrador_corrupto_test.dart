// 1.50 S2-4 (A10-26·j): el borrador de guía corrupto se
// descarta avisándolo una vez en lenguaje llano.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-26·j · descarte del borrador corrupto con aviso llano', () {
    final src = File('lib/ui/guia_editor.dart').readAsStringSync();
    expect(src.contains('El borrador guardado estaba dañado'), isTrue);
    expect(src.contains('addPostFrameCallback'), isTrue);
    final i = src.indexOf('El borrador guardado estaba dañado');
    final tramo = src.substring(i - 200, i + 400);
    expect(tramo.contains('mostrarSnack'), isTrue);
  });
}
