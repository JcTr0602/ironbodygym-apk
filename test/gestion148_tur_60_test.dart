/// P-GES-60 (Gestión 1.48, F-TUR): el patrón guardado no se
/// pisa ni se pierde — la forma inválida activa el mismo
/// bloqueo que el fallo de lectura.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/turnos_resolucion.dart';

void main() {
  group('patronTurnosFormaValida (P-GES-60)', () {
    test('sin patrón guardado (null) es válido', () {
      expect(patronTurnosFormaValida(null), isTrue);
    });

    test('patrón normal válido', () {
      expect(
        patronTurnosFormaValida({
          '1': {'manana': 'Duany', 'tarde': 'Gabriel'},
          '6': {'manana': 'Duany'},
          '3': {'manana': null},
        }),
        isTrue,
      );
    });

    test('lo que no es un mapa no es válido', () {
      expect(patronTurnosFormaValida('Duany'), isFalse);
      expect(patronTurnosFormaValida(42), isFalse);
      expect(patronTurnosFormaValida(['manana']), isFalse);
    });

    test('día fuera de 1..7 no es válido', () {
      expect(
          patronTurnosFormaValida({
            '8': {'manana': 'Duany'}
          }),
          isFalse);
      expect(
          patronTurnosFormaValida({
            '0': {'manana': 'Duany'}
          }),
          isFalse);
      expect(
          patronTurnosFormaValida({
            'lunes': {'manana': 'Duany'}
          }),
          isFalse);
    });

    test('domingo con franjas no es válido (no representable)',
        () {
      expect(
          patronTurnosFormaValida({
            '7': {'manana': 'Duany'}
          }),
          isFalse);
      // Domingo presente pero vacío: representable.
      expect(patronTurnosFormaValida({'7': {}}), isTrue);
    });

    test('tarde de sábado no es válida (el editor la perdería)',
        () {
      expect(
          patronTurnosFormaValida({
            '6': {'tarde': 'Gabriel'}
          }),
          isFalse);
    });

    test('franja desconocida o nombre no textual: no válido',
        () {
      expect(
          patronTurnosFormaValida({
            '1': {'noche': 'Duany'}
          }),
          isFalse);
      expect(
          patronTurnosFormaValida({
            '1': {'manana': 123}
          }),
          isFalse);
      expect(
          patronTurnosFormaValida({
            '1': 'Duany'
          }),
          isFalse);
    });
  });
}
