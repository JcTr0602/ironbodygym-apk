// 1.50 · A2-29·C — diasAbierta con suelo en 0: creadaEn en el
// futuro (reloj desfasado) no muestra días negativos.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/modelos/incidencia.dart';
import 'package:ironbody_gym/tiempo.dart';

void main() {
  test('creadaEn futura: 0 días, no negativos', () {
    final i = Incidencia(
      id: 'i1',
      descripcion: 'x',
      creadaPor: 'Jc',
      creadaEn: ahoraHabana().add(const Duration(days: 3)),
    );
    expect(i.diasAbierta, 0);
  });

  test('creadaEn hace 5 días: 5', () {
    final i = Incidencia(
      id: 'i1',
      descripcion: 'x',
      creadaPor: 'Jc',
      creadaEn: ahoraHabana().subtract(const Duration(days: 5)),
    );
    expect(i.diasAbierta, 5);
  });
}
