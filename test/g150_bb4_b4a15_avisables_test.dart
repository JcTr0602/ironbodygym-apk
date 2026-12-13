/// 1.50 (B4a-15): el conteo de avisables de la pasada —
/// fuera ya avisados, Casa, pausados y sin teléfono: el
/// denominador y el resumen ya no cuentan como «sin
/// avisar» a quien la pasada salta por diseño.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  test('solo cuentan los avisables reales', () {
    final filas = <Map<String, dynamic>>[
      {'id': 1, 'nombre': 'Avisable', 'telefono': '58191111'},
      {'id': 2, 'nombre': 'Ya avisado', 'telefono': '58192222'},
      {'id': 3, 'nombre': 'Pausado', 'telefono': '58193333'},
      {'id': 4, 'nombre': 'Sin teléfono'},
      {'id': 5, 'nombre': 'Con móvil', 'movil': '58195555'},
    ];
    expect(
        conteoAvisablesPasada(filas, avisados: {2}, pausados: {3}),
        2,
        reason: 'el de teléfono fijo y el de móvil');
  });

  test('lista vacía: cero', () {
    expect(conteoAvisablesPasada(const [], avisados: {}, pausados: {}), 0);
  });
}
