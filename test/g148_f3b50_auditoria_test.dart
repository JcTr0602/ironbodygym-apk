import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/auditoria.dart';

/// F3B-50 · Auditoría: tabla «Antes | Después» solo con
/// los campos que cambiaron.
void main() {
  group('F3B-50 · filasAntesDespues', () {
    test('solo campos cambiados, con etiqueta y ambos valores', () {
      final filas = filasAntesDespues({
        'telefono': '52345678',
        'nombre': 'Ana Pérez',
        'carnet': '95010112345',
        'antes': {
          'telefono': '51234567',
          'nombre': 'Ana Pérez',
          'carnet': '95010112345',
        },
      });
      expect(filas.length, 1);
      expect(filas.single.campo, 'teléfono');
      expect(filas.single.antes, '51234567');
      expect(filas.single.despues, '52345678');
    });

    test('sin foto previa no hay filas', () {
      expect(filasAntesDespues({'telefono': '1'}), isEmpty);
      expect(filasAntesDespues({'antes': 'basura'}), isEmpty);
    });

    test('lineasAntesDespues hereda el filtro de cambios', () {
      final lineas = lineasAntesDespues({
        'nombre': 'Ana',
        'antes': {'nombre': 'Ana'},
      });
      expect(lineas, isEmpty);
    });

    test('vacío se lee «—» en la tabla', () {
      final filas = filasAntesDespues({
        'notas': 'nueva nota',
        'antes': {'notas': null},
      });
      expect(filas.single.antes, '—');
      expect(filas.single.despues, 'nueva nota');
    });
  });
}
