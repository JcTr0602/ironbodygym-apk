// 1.50 B1a-08: la rejilla rellena su hueco con celda neutra,
// sin expandir la impar (F2H-06) y sin mover posiciones (F3H-06).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();

  test('ningún hueco de la rejilla es un SizedBox.shrink', () {
    final ini = s.indexOf('Widget _rejillaPuertas({');
    final rej = s.substring(ini, s.indexOf('Widget _puertaRejilla({', ini));
    expect(rej, isNot(contains('SizedBox.shrink()')));
    expect(rej, contains('_celdaNeutraRejilla()'));
    // La impar no se expande: las celdas siguen en Expanded
    // dentro de la Row de dos, como siempre.
    expect(rej, contains('Expanded('));
  });

  test('la celda neutra existe, sin toque ni contenido', () {
    final ini = s.indexOf('Widget _celdaNeutraRejilla()');
    final celda = s.substring(ini, s.indexOf('Widget _puertaRejilla({', ini));
    expect(celda, contains('DecoratedBox'));
    expect(celda, isNot(contains('InkWell')));
    expect(celda, isNot(contains('onTap')));
  });
}
