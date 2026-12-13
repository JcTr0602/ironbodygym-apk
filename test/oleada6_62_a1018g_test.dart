/// Oleada 6-2 · A10-18·g — la gravedad del diagnóstico se
/// detecta tras el prefijo de marca de agua de los valores
/// wm_* («… · filas=N · ERROR: …»), no solo al inicio.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';

void main() {
  test('A10-18·g · ERROR tras el prefijo wm es grave', () {
    expect(
        gravedadEstadoDiag('2026-12-01T10:00 · filas=3 · ERROR: sin red'),
        0);
    expect(gravedadEstadoDiag('ERROR: directo'), 0);
  });

  test('A10-18·g · SIN VERIFICAR tras el prefijo es 1 y OK es 2', () {
    expect(gravedadEstadoDiag('2026-12-01 · filas=3 · SIN VERIFICAR (x)'),
        1);
    expect(gravedadEstadoDiag('2026-12-01 · filas=3 · OK'), 2);
  });
}
