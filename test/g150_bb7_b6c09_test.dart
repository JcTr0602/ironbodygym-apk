/// 1.50 (B6c-09, MATIZADA) — tokens semánticos de espacio
/// con los valores vigentes (sin cambio de densidad; la
/// subida de separación 8→12 queda para captura de Jc).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-09: tokens semánticos = valores vigentes', () {
    expect(AppEspacio.separacionTarjetas, AppEspacio.sm);
    expect(AppEspacio.margenPagina, AppEspacio.lg);
    expect(AppEspacio.aireSeccion, AppEspacio.xl);
  });
}
