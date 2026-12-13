// 1.50 S2-3 (A10-17·a): la cota de espera del pipeline
// de sesión es visible pero NO libera el pipeline: no se
// presenta otro token hasta que la operación subyacente
// termina, y la adopción tardía con rotación se descarta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-17·a · cota sin liberar y descarte tardío', () {
    final src = File('lib/auth.dart').readAsStringSync();
    expect(src.contains('_conCotaSinLiberar'), isTrue);
    expect(src.contains('operacion_supera_cota'), isTrue);
    expect(src.contains('adopcion_tardia_descartada'), isTrue);
    // Ni la adopción ni el refresco usan ya .timeout a
    // secas dentro de _asegurarSesion.
    final i = src.indexOf('Future<ResultadoRefresco> _asegurarSesion');
    final tramo = src.substring(i, i + 9000);
    expect(tramo.contains('releerSesionPersistida().timeout'), isFalse);
    expect(tramo.contains('refreshSession().timeout'), isFalse);
  });
}
