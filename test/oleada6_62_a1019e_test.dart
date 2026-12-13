/// Oleada 6-2 · A10-19·e — esDescartesDineroIlegible
/// distingue vacío/ausente (sin evidencia) de contenido
/// que no decodifica a lista (evidencia a preservar).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  test('A10-19·e · ilegible vs vacío vs válido', () {
    expect(esDescartesDineroIlegible(null), isFalse);
    expect(esDescartesDineroIlegible(''), isFalse);
    expect(esDescartesDineroIlegible('[]'), isFalse);
    expect(esDescartesDineroIlegible('[{"uuid":"x"}]'), isFalse);
    expect(esDescartesDineroIlegible('{"roto":'), isTrue);
    expect(esDescartesDineroIlegible('{"no":"lista"}'), isTrue);
  });
}
