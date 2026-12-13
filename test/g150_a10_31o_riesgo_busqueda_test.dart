// 1.50 · A10-31·o: el filtro de Riesgo pliega mayúsculas
// y tildes en ambos lados — buscar «jose» encuentra a
// «José» y «JOSE» también (antes, toLowerCase a secas
// dejaba falsos negativos con las tildes del padrón).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/riesgo.dart';

FilaRiesgo _fila(String nombre, {String telefono = '51234567'}) =>
    FilaRiesgo(
      id: 1,
      wa: '',
      telefono: telefono,
      nombre: nombre,
      ultimoPago: '',
      haceDias: 40,
      nPagos: 3,
      total: 3000,
    );

void main() {
  group('A10-31·o · filaRiesgoCoincide', () {
    test('sin tilde en la búsqueda encuentra el nombre con tilde', () {
      expect(filaRiesgoCoincide(_fila('José Pérez'), 'jose'), isTrue);
      expect(filaRiesgoCoincide(_fila('José Pérez'), 'PEREZ'), isTrue);
    });

    test('mayúsculas en ambos lados coinciden', () {
      expect(filaRiesgoCoincide(_fila('MARÍA Núñez'), 'maria nunez'),
          isTrue);
      expect(filaRiesgoCoincide(_fila('maría núñez'), 'MARIA'), isTrue);
    });

    test('consulta vacía coincide con todo; otra persona no', () {
      expect(filaRiesgoCoincide(_fila('José Pérez'), '  '), isTrue);
      expect(filaRiesgoCoincide(_fila('José Pérez'), 'luis'), isFalse);
    });

    test('el teléfono sigue encontrándose por dígitos', () {
      expect(
          filaRiesgoCoincide(_fila('Ana'), '5123'), isTrue);
      expect(
          filaRiesgoCoincide(_fila('Ana'), '9999'), isFalse);
    });
  });
}
