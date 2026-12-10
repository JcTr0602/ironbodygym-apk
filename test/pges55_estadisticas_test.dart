import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/estadisticas_servicios.dart';

void main() {
  group('P-GES-55 cubetaFechaEstadistica', () {
    test('fecha válida conserva su día', () {
      expect(cubetaFechaEstadistica('2026-12-10'), '2026-12-10');
      expect(cubetaFechaEstadistica('2026-12-10T08:30:00'),
          '2026-12-10');
    });
    test('fecha ausente o imposible cae en «sin asignar»', () {
      expect(cubetaFechaEstadistica(null), 'sin asignar');
      expect(cubetaFechaEstadistica(''), 'sin asignar');
      expect(cubetaFechaEstadistica('2026-02-31'), 'sin asignar');
      expect(cubetaFechaEstadistica('ayer'), 'sin asignar');
    });
    test('contarSinFechaAsignada cuenta solo las de la cubeta', () {
      expect(
          contarSinFechaAsignada([
            {'fecha': '2026-12-10'},
            {'fecha': ''},
            {'fecha': '2026-13-01'},
            {'fecha': '2026-12-09'},
          ]),
          2);
    });
  });

  group('P-GES-55 textoSeguroEstadistica', () {
    test('null y «null» se leen «—»', () {
      expect(textoSeguroEstadistica(null), '—');
      expect(textoSeguroEstadistica('null'), '—');
      expect(textoSeguroEstadistica(''), '—');
    });
    test('los valores reales pasan', () {
      expect(textoSeguroEstadistica('Creatina'), 'Creatina');
      expect(textoSeguroEstadistica(12), '12');
      expect(textoSeguroEstadistica(0), '0');
    });
  });
}
