/// 1.37 (ASYNC-03, SYNC-03 adjudicado) —
/// `sincronizarScopeDetallado` sellaba «Sincronizado» y
/// disparaba el gancho de éxito mirando solo la bajada del
/// alcance, sin leer el veredicto del push global que corre
/// primero. Aquí se fija la regla pura del sello: éxito
/// completo = bajada limpia Y push limpio, como en run() y
/// push(). (El ciclo completo del alcance exige red y
/// sesión; su cableado se verifica por la regla pura y por
/// la suite del frente de sync.)
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('alcanceSellableComoExito', () {
    test('bajada limpia y push limpio: éxito', () {
      expect(
          alcanceSellableComoExito(fallidasScope: 0, pushLimpio: true),
          isTrue);
    });

    test('bajada limpia pero push golpeado: NO es éxito', () {
      expect(
          alcanceSellableComoExito(fallidasScope: 0, pushLimpio: false),
          isFalse);
    });

    test('push limpio pero bajada con fallidas: NO es éxito', () {
      expect(
          alcanceSellableComoExito(fallidasScope: 3, pushLimpio: true),
          isFalse);
    });

    test('ambas piernas golpeadas: NO es éxito', () {
      expect(
          alcanceSellableComoExito(fallidasScope: 1, pushLimpio: false),
          isFalse);
    });
  });
}
