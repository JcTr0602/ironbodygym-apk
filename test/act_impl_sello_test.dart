/// ACT-IMPL-12 (frente Actividad): la red de seguridad de la
/// compuerta del sello de actividad. La igualdad de sellos
/// sola congelaría el feed para siempre si el puente dejara
/// de publicar el sello: el salto exige además un avance (o
/// una verificación) del sello local hace menos de 24 h.
/// Función pura: selloActividadPermiteSalto.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  final ahora = DateTime(2026, 11, 26, 12, 0);

  group('selloActividadPermiteSalto', () {
    test('sellos iguales, feed guardado y avance reciente: salta', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: true,
              ultimoAvance: ahora.subtract(const Duration(hours: 3)),
              ahora: ahora),
          isTrue);
    });

    test('sellos distintos: nunca salta', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: false,
              hayFeedGuardado: true,
              ultimoAvance: ahora.subtract(const Duration(hours: 1)),
              ahora: ahora),
          isFalse);
    });

    test('sin feed guardado: nunca salta', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: false,
              ultimoAvance: ahora.subtract(const Duration(hours: 1)),
              ahora: ahora),
          isFalse);
    });

    test('sin marca de avance (primer ciclo tras actualizar): '
        'fuerza la bajada', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: true,
              ultimoAvance: null,
              ahora: ahora),
          isFalse);
    });

    test('avance de hace 24 h o más: fuerza la bajada', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: true,
              ultimoAvance: ahora.subtract(const Duration(hours: 24)),
              ahora: ahora),
          isFalse);
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: true,
              ultimoAvance: ahora.subtract(const Duration(days: 7)),
              ahora: ahora),
          isFalse);
    });

    test('justo dentro de la ventana (23 h 59 min): salta', () {
      expect(
          selloActividadPermiteSalto(
              sellosIguales: true,
              hayFeedGuardado: true,
              ultimoAvance: ahora
                  .subtract(const Duration(hours: 23, minutes: 59)),
              ahora: ahora),
          isTrue);
    });
  });
}
