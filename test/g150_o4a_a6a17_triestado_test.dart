// 1.50 · A6a-17 (ADJ-150-11) — triestado en _suplementosDe y en
// los bloques tarifa/fiado/congelación de _cargarInterno:
// un fallo de lectura local ya no se afirma como vacío/cero.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('_suplementosDe devuelve triestado y no traga el fallo como []',
      () {
    expect(src,
        contains('Future<({bool ok, List<Map<String, dynamic>> datos})> '
            '_suplementosDe'));
    expect(src, contains('(ok: false, datos: <Map<String, dynamic>>[])'));
    expect(src, isNot(contains('catch (_) {\n      return [];\n    }\n  }')));
  });

  test('los bloques de _cargarInterno marcan desconocido al fallar', () {
    expect(src, contains('tarifaDesconocida = true'));
    expect(src, contains('fiadoDesconocido = true'));
    expect(src, contains('congelacionDesconocida = true'));
    // El ok de deClienteTri ya no se descarta con .then((r) => r.datos):
    expect(src, isNot(contains('.then((r) => r.datos)')));
    expect(src, contains('if (!rCong.ok)'));
  });

  test('las banderas llegan al estado y la tarifa lo enseña', () {
    expect(src, contains('_suplementosError = !suplementosOk'));
    expect(src, contains('_tarifaDesconocida = tarifaDesconocida'));
    expect(src, contains("if (_tarifaDesconocida) return 'No se pudo comprobar';"));
  });

  test('el historial completo conserva la muestra si la relectura falla',
      () {
    expect(src, contains('!suplementosTri.ok'));
  });
}
