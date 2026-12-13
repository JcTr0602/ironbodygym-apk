// 1.50 (A9d-22): el predicado ÚNICO de exclusión de los
// selectores de entrenadores — rol de mando con trim y
// bloqueado en cualquier codificación del espejo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/turno_service.dart';

void main() {
  group('usuarioApkExcluidoDeTurnos', () {
    test('entrenador normal no se excluye', () {
      expect(
          usuarioApkExcluidoDeTurnos(
              {'rol': 'entrenador', 'bloqueado': false}),
          isFalse);
      expect(usuarioApkExcluidoDeTurnos({'rol': null}), isFalse);
      expect(usuarioApkExcluidoDeTurnos({}), isFalse);
    });

    test('rol de mando se excluye con trim y mayúsculas', () {
      for (final rol in ['owner', ' Owner ', 'DUENO', 'dueño', 'admin']) {
        expect(usuarioApkExcluidoDeTurnos({'rol': rol}), isTrue,
            reason: 'rol=$rol');
      }
    });

    test('bloqueado se excluye en cualquier codificación', () {
      for (final b in [true, 1, 'true', ' TRUE ', '1']) {
        expect(
            usuarioApkExcluidoDeTurnos(
                {'rol': 'entrenador', 'bloqueado': b}),
            isTrue,
            reason: 'bloqueado=$b');
      }
    });

    test('bloqueado en falso no excluye', () {
      for (final b in [false, 0, 'false', '0', null]) {
        expect(
            usuarioApkExcluidoDeTurnos(
                {'rol': 'entrenador', 'bloqueado': b}),
            isFalse,
            reason: 'bloqueado=$b');
      }
    });
  });
}
