import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cumpleanos.dart';

/// F3B-48 · Cumpleaños: grupos por fecha Hoy / Esta
/// semana / Este mes.
void main() {
  group('F3B-48 · grupoCumpleanos', () {
    test('mapea los días a su grupo', () {
      expect(grupoCumpleanos(0), 'Hoy');
      expect(grupoCumpleanos(1), 'Esta semana');
      expect(grupoCumpleanos(7), 'Esta semana');
      expect(grupoCumpleanos(8), 'Este mes');
      expect(grupoCumpleanos(30), 'Este mes');
    });

    test('sin dato de días no hay grupo', () {
      expect(grupoCumpleanos(null), isNull);
    });
  });
}
