import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_procedencia.dart';

void main() {
  group('P-GES-70 · procedencia del borrador y huecos', () {
    test('tres líneas: texto, macros completos y objetivo', () {
      final l = lineasProcedenciaBorrador(
          traeTexto: true,
          traeMacros: true,
          kcal: 2000,
          proteinaG: 120,
          carbosG: 200,
          grasasG: 60,
          objetivo: 'Ganar masa');
      expect(l.length, 3);
      expect(l[0], contains('del borrador'));
      expect(l[1], 'Macros: del borrador');
      expect(l[2], contains('Ganar masa'));
    });

    test('macros parciales nombran los que faltan', () {
      final l = lineasProcedenciaBorrador(
          traeTexto: true,
          traeMacros: true,
          kcal: 2000,
          proteinaG: null,
          carbosG: 200,
          grasasG: null,
          objetivo: '');
      expect(l[1], contains('parciales'));
      expect(l[1], contains('proteína'));
      expect(l[1], contains('grasas'));
      expect(l[1], isNot(contains('kcal')));
      expect(l[2], contains('no trae objetivo'));
    });

    test('sin claves de macros no se afirma nada del borrador', () {
      final l = lineasProcedenciaBorrador(
          traeTexto: false, traeMacros: false, objetivo: 'x');
      expect(l[1], 'Macros: el borrador no trae macros');
      expect(l[0], contains('sin texto'));
    });

    test('huecos: objetivo vacío y macros por nombre', () {
      final h = huecosDelPlan(objetivo: ' ', kcal: 100, grasasG: 10);
      expect(h, contains('El objetivo está vacío'));
      expect(h, contains('Falta el macro: proteína'));
      expect(h, contains('Falta el macro: carbohidratos'));
      expect(h, isNot(contains('Falta el macro: kcal')));
      expect(huecosDelPlan(
          objetivo: 'Bajar',
          kcal: 1,
          proteinaG: 1,
          carbosG: 1,
          grasasG: 1), isEmpty);
    });
  });
}
