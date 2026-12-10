/// F2F-06 · Actividad: identidad y comparativa sin inventos.
library;
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  test('el centinela «Cliente N» no es un nombre', () {
    expect(nombreRealActividad('Cliente 42'), isNull);
    expect(nombreRealActividad(''), isNull);
    expect(nombreRealActividad(null), isNull);
    expect(nombreRealActividad('Ana Pérez'), 'Ana Pérez');
  });
  test('rango de 1 día: etiqueta en singular', () {
    final ahora = DateTime(2026, 11, 11, 22, 0);
    final r = rangoAnteriorActividad('rango', ahora,
        rangoIni: DateTime(2026, 11, 10), rangoFin: DateTime(2026, 11, 10));
    expect(r?.$3, '1 día previo');
  });
}
