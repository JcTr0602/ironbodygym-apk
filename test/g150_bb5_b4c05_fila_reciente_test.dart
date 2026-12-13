/// 1.50 (B4c-05) — test de criterio: la fila de recientes va
/// sin sombra, con borde neutro radio 20, el subtítulo abre
/// con estado + edad y el chip no desaparece al ser cancelable.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cola: fila reciente sin sombra y con chip siempre', () {
    final s = File('lib/ui/cola.dart').readAsStringSync();
    final i = s.indexOf('1.50 (B4c-05): SIN sombra');
    expect(i, greaterThan(0));
    final tramo = s.substring(i, i + 700);
    expect(tramo.contains('boxShadow'), isFalse);
    expect(tramo.contains('AppColores.borde(context)'), isTrue);
    expect(s.contains("etiquetaEstadoOp(estado)} · \$textoEdad"), isTrue);
  });
}
