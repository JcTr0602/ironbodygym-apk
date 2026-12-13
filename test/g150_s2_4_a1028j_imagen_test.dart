// 1.50 S2-4 (A10-28·j): si la imagen decidida no sube, no se
// publica; publicar sin imagen solo por elección expresa.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-28·j · elección expresa de publicar sin imagen', () {
    final src = File('lib/ui/gympedia_editor.dart').readAsStringSync();
    expect(src.contains('La imagen no se pudo subir'), isTrue);
    expect(src.contains('Publicar sin imagen'), isTrue);
    final i = src.indexOf('La imagen no se pudo subir');
    final tramo = src.substring(i, i + 1500);
    expect(tramo.contains('if (sinImagen != true) return;'), isTrue);
    expect(tramo.contains('_tieneImagen = false;'), isTrue);
    expect(tramo.contains('a = _articuloActual();'), isTrue);
  });
}
