// 1.50 (A4B-16): ni la pantalla ni la banda cachean el
// false transitorio de la vía ligera: la clave se
// suelta al fallar y el resultado se aplica solo si la
// oferta sigue vigente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A4B-16 · claves liberadas tras error de evaluación', () {
    final pantalla =
        File('lib/ui/actualizar_app_screen.dart').readAsStringSync();
    final i = pantalla.indexOf('void _evaluarLigera()');
    final bloque = pantalla.substring(i, i + 1400);
    expect(bloque.contains("oferta.parche!.sha256"), isTrue);
    expect(bloque.contains('_ligeraDeRelease = null'), isTrue);
    expect(bloque.contains('_ligeraDeRelease == clave'), isTrue);

    final banda =
        File('lib/ui/banda_actualizacion.dart').readAsStringSync();
    expect(banda.contains('_claveEvaluada = null'), isTrue);
  });
}
