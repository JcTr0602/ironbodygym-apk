// 1.50 (A3a-25): fail-closed anti-duplicado — un payload
// ilegible de una op candidata aborta el encolado con un
// error accionable, no se traga y se encola el duplicado.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  group('A3a-25 · payloadCandidataAntiDuplicado', () {
    test('payload válido decodifica', () {
      expect(payloadCandidataAntiDuplicado('{"a": 1}', 'x')['a'], 1);
    });

    test('payload ilegible: Exception accionable que lo nombra', () {
      expect(
        () => payloadCandidataAntiDuplicado('no-json{', 'liquidación'),
        throwsA(predicate((e) =>
            e is Exception &&
            '$e'.contains('operación pendiente ilegible') &&
            '$e'.contains('liquidación'))),
      );
    });

    test('payload que no es mapa: también fail-closed', () {
      expect(() => payloadCandidataAntiDuplicado('[1,2]', 'x'),
          throwsException);
      expect(() => payloadCandidataAntiDuplicado(null, 'x'),
          throwsException);
    });
  });
}
