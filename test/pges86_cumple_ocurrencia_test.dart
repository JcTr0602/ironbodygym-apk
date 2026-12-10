/// P-GES-86 (Gestión 1.48): regalo de cumpleaños por
/// OCURRENCIA — la clave y el criterio dejan de ser el año
/// civil: una ocurrencia a caballo entre diciembre y enero
/// comparte identidad, y las claves legadas por año se siguen
/// leyendo en los bordes.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  group('P-GES-86 · clave por ocurrencia', () {
    test('la clave nombra la fecha de la celebración, no el año', () {
      expect(claveRegaloCumpleOcurrencia(7, '2027-01-02'),
          'regalo_cumple_7_2027-01-02');
    });

    test('la misma ocurrencia dic/ene produce la misma clave '
        'se mire desde diciembre o desde enero', () {
      // Cumple el 2 de enero: en diciembre se ve como la
      // ocurrencia 2027-01-02; en enero, la misma.
      final desdeDiciembre =
          ocurrenciaIsoDe(DateTime.utc(2026, 12, 30).add(const Duration(days: 3)));
      final desdeEnero = ocurrenciaIsoDe(DateTime.utc(2027, 1, 2));
      expect(desdeDiciembre, desdeEnero);
      expect(claveRegaloCumpleOcurrencia(7, desdeDiciembre),
          claveRegaloCumpleOcurrencia(7, desdeEnero));
    });
  });

  group('P-GES-86 · años legados que se siguen leyendo', () {
    test('ocurrencia de enero: el regalo pudo escribirse en diciembre', () {
      expect(aniosLegadosRegaloCumple('2027-01-02'),
          containsAll(<int>[2027, 2026]));
    });
    test('ocurrencia de diciembre: el regalo tardío pudo escribirse en enero', () {
      expect(aniosLegadosRegaloCumple('2026-12-30'),
          containsAll(<int>[2026, 2027]));
    });
    test('ocurrencia de mitad de año: solo su año', () {
      expect(aniosLegadosRegaloCumple('2026-06-15'), [2026]);
    });
  });

  group('P-GES-86 · ocurrencia vigente de una fila', () {
    final fila = <String, dynamic>{
      'id': 7,
      'fecha_nacimiento': '1990-01-02',
    };

    test('el 30 de diciembre la ocurrencia vigente es el 2 de enero próximo',
        () {
      final o = ocurrenciaCumpleVigente(fila, DateTime(2026, 12, 30));
      expect(o, DateTime.utc(2027, 1, 2));
    });

    test('el 5 de enero la ocurrencia vigente sigue siendo el 2 de enero '
        '(regalo tardío atado a la misma ocurrencia)', () {
      final o = ocurrenciaCumpleVigente(fila, DateTime(2027, 1, 5));
      expect(o, DateTime.utc(2027, 1, 2));
    });

    test('pasada la ventana de 30 días, manda la ocurrencia siguiente', () {
      final o = ocurrenciaCumpleVigente(fila, DateTime(2027, 2, 20));
      expect(o, DateTime.utc(2028, 1, 2));
    });

    test('sin fecha de nacimiento no hay ocurrencia', () {
      expect(
          ocurrenciaCumpleVigente(
              <String, dynamic>{'id': 7}, DateTime(2026, 12, 30)),
          isNull);
    });
  });
}
