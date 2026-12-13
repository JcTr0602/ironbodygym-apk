// 1.50 (A2-21·A): cuentaCasaDe acepta el 'true' normalizado
// (unificado con flagTol) y columnasGuiaEquipos normaliza
// también el 'false' textual.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';

void main() {
  group('A2-21·A · cuentaCasaDe', () {
    test("'true' textual y normalizado es Casa", () {
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': 'true'}), isTrue);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': ' TRUE '}), isTrue);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': 'True'}), isTrue);
    });

    test('formas previas se conservan', () {
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': 1}), isTrue);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': true}), isTrue);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': '1'}), isTrue);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': 0}), isFalse);
      expect(LocalDb.cuentaCasaDe({'cuenta_casa': 'false'}), isFalse);
      expect(LocalDb.cuentaCasaDe({}), isFalse);
    });
  });

  group('A2-21·A · columnasGuiaEquipos activo textual', () {
    int activoDe(dynamic v) =>
        LocalDb.columnasGuiaEquipos({'activo': v})['activo'] as int;

    test("'false' en cualquier caso es 0", () {
      expect(activoDe('false'), 0);
      expect(activoDe('False'), 0);
      expect(activoDe(' FALSE '), 0);
    });

    test("'true' en cualquier caso es 1; numéricos como antes", () {
      expect(activoDe('True'), 1);
      expect(activoDe('0'), 0);
      expect(activoDe('1'), 1);
      expect(activoDe(true), 1);
      expect(activoDe(false), 0);
    });
  });
}
