// 1.50 S2-3 (A10-22·c): si el filtro de ruta no resuelve
// el autor, Actividad avisa y el usuario elige ver todo —
// nunca un vacío silencioso.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-22·c · resolución con estado y aviso con elección', () {
    final src = File('lib/ui/actividad.dart').readAsStringSync();
    expect(src.contains('_rutaSinResolver'), isTrue);
    expect(src.contains('_resolverRutaAutor'), isTrue);
    expect(src.contains('No se pudo resolver el autor de este aviso'),
        isTrue);
    expect(src.contains("child: const Text('Ver todo')"), isTrue);
    // La resolución ya no va en un catch tragado.
    expect(src.contains('ruta_autor_fallo'), isTrue);
  });
}
