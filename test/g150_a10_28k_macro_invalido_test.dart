/// A10-28·k (Gestión 1.50) — el mecanismo que nombran el
/// guardado y la vista previa del editor de planes: cada
/// macro inválido se identifica POR SU CAMPO (el mensaje
/// de parsearMacro), no con la lista genérica de los
/// cuatro; vacío sigue siendo válido (sin dato).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';

void main() {
  test('A10-28·k · cada campo inválido se nombra a sí mismo', () {
    for (final campo in ['kcal', 'proteína', 'carbohidratos', 'grasas']) {
      expect(
        () => parsearMacro('abc', campo),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains(campo))),
      );
    }
  });

  test('A10-28·k · fuera de rango también nombra el campo; '
      'vacío y entero válido pasan', () {
    expect(
      () => parsearMacro('99999', 'kcal'),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('kcal'))),
    );
    expect(parsearMacro('', 'kcal'), isNull);
    expect(parsearMacro(' 2000 ', 'kcal'), 2000);
  });
}
