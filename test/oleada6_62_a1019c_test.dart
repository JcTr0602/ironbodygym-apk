/// Oleada 6-2 · A10-19·c — la marca de lectura de Actividad
/// va segmentada por cuenta: dos cuentas en el mismo
/// teléfono tienen claves distintas y la legacy global no
/// es ninguna de ellas.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  test('A10-19·c · clave por cuenta', () {
    expect(claveActividadVista('jc'), 'actividad_vista_ts_jc');
    expect(claveActividadVista('gabriel'),
        isNot(claveActividadVista('jc')));
    expect(claveActividadVista(''), 'actividad_vista_ts_anon');
    expect(claveActividadVista('jc'), isNot('actividad_vista_ts'));
  });
}
