/// A10-28·o (Gestión 1.50) — la derivación de la tasa y
/// la variación en Estadísticas de Adopción tolera el
/// valor en texto numérico y degrada a null («—») ante
/// cualquier otra cosa, sin el cast `as num?` que
/// reventaba el build.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/estadisticas_adopcion.dart';

void main() {
  test('A10-28·o · numeroToleranteEstadisticas', () {
    expect(numeroToleranteEstadisticas(0.75), 0.75);
    expect(numeroToleranteEstadisticas(3), 3.0);
    expect(numeroToleranteEstadisticas('0.5'), 0.5);
    expect(numeroToleranteEstadisticas(' -12.5 '), -12.5);
    expect(numeroToleranteEstadisticas('basura'), isNull);
    expect(numeroToleranteEstadisticas(null), isNull);
    expect(numeroToleranteEstadisticas(true), isNull);
    expect(numeroToleranteEstadisticas(const []), isNull);
  });
}
