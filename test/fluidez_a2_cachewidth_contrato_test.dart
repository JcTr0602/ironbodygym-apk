/// 1.52 · FLUIDEZ a2 (auditoría de fluidez/UX, hallazgo 6):
/// contrato de decodificación acotada — TODO `Image.file(` de
/// lib/ declara cacheWidth o cacheHeight según su hueco.
///
/// El censo de la auditoría dijo «~26 de 27 sin acotar», pero
/// la verificación sitio a sitio sobre el árbol real encontró
/// solo 3 sin acotar (ajustes: avatar; suplementos: miniatura
/// del editor; detalle_incidencia: visor a pantalla completa):
/// los otros 24 ya acotaban en líneas siguientes a la llamada.
/// Este test pinea el contrato completo para que ningún sitio
/// nuevo nazca sin acotar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Extrae las llamadas `Image.file(...)` con su posición.
Iterable<({String ruta, int linea, String llamada})> _llamadas(
    Directory raiz) sync* {
  for (final e in raiz.listSync(recursive: true)) {
    if (e is! File || !e.path.endsWith('.dart')) continue;
    final src = e.readAsStringSync();
    var desde = 0;
    while (true) {
      final i = src.indexOf('Image.file(', desde);
      if (i < 0) break;
      var profundidad = 0;
      var j = i + 'Image.file'.length;
      for (; j < src.length; j++) {
        if (src[j] == '(') profundidad++;
        if (src[j] == ')') {
          profundidad--;
          if (profundidad == 0) break;
        }
      }
      yield (
        ruta: e.path,
        linea: '\n'.allMatches(src.substring(0, i)).length + 1,
        llamada: src.substring(i, j + 1),
      );
      desde = j + 1;
    }
  }
}

void main() {
  test('a2: ningún Image.file de lib/ decodifica sin acotar', () {
    final llamadas = _llamadas(Directory('lib')).toList();
    expect(llamadas.length, greaterThanOrEqualTo(27),
        reason: 'el censo de la auditoría contó 27 sitios');
    final sinAcotar = [
      for (final l in llamadas)
        if (!l.llamada.contains('cacheWidth') &&
            !l.llamada.contains('cacheHeight'))
          '${l.ruta}:${l.linea}',
    ];
    expect(sinAcotar, isEmpty,
        reason: 'Image.file sin cacheWidth/cacheHeight: $sinAcotar');
  });
}
