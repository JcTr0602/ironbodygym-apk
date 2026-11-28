/// SYNC-1 B-04 (auditoría Neon 4, CONFIRMADA): al volver a
/// primer plano, la app empujaba lo reclamable pero NO
/// bajaba nada — los cambios de otros entrenadores
/// esperaban al pull temporizado (2 min) o al ciclo
/// horario. Ahora _alVolverPrimerPlano dispara también un
/// pull si la última bajada real tiene más de 60 s (o no
/// hubo ninguna), juzgado con el criterio único de
/// frescura (syncEsFresca sobre ultimaBajadaReal, contra
/// el instante UTC real). El pull toma su propio candado:
/// con un ciclo en curso devuelve «en curso» sin tocar
/// nada.
///
/// Cobertura: contrato de fuente sobre main.dart (la
/// pieza vive en el State de la app: montar el árbol
/// entero para este gesto es desproporcionado) + unidad
/// de la compuerta de frescura con la ventana exacta de
/// la pieza (60 s, ambos lados del umbral). La parte del
/// veredicto sobre el pull temporizado de 2 min sin
/// compuerta queda documentada en el informe, sin tocar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('B-04 · contrato de fuente (main.dart)', () {
    final main = File('lib/main.dart').readAsStringSync();

    test('la vuelta a primer plano dispara el pull '
        'condicionado junto al push', () {
      final i = main.indexOf('Future<void> _alVolverPrimerPlano()');
      expect(i, isNonNegative);
      final cuerpo = main.substring(i, i + 2600);
      expect(cuerpo, contains('unawaited(_pushSiReclamablesAlVolver());'));
      expect(cuerpo, contains('unawaited(_pullSiBajadaViejaAlVolver());'),
          reason: 'la vuelta ya no baja: volvió el defecto '
              'B-04');
    });

    test('el ayudante juzga con ultimaBajadaReal y la '
        'ventana de 60 s antes de pull()', () {
      final i = main.indexOf('Future<void> _pullSiBajadaViejaAlVolver()');
      expect(i, isNonNegative);
      final cuerpo = main.substring(i, i + 900);
      expect(cuerpo, contains('ultimaBajadaReal()'));
      expect(cuerpo, contains('syncEsFresca('));
      expect(cuerpo, contains('Duration(seconds: 60)'));
      expect(cuerpo, contains('ahoraUtcReal()'),
          reason: 'la frescura se juzga contra el instante '
              'UTC real (doctrina M4A-06), no contra la '
              'pared naive');
      expect(cuerpo, contains('SyncEngine.instance.pull()'));
    });
  });

  group('B-04 · la compuerta de 60 s (unidad)', () {
    final ahora = DateTime.utc(2026, 11, 28, 12, 0, 0);
    const ventana = Duration(seconds: 60);

    test('sin bajada previa: no fresca ⇒ pull', () {
      expect(syncEsFresca(null, ahora, ventana: ventana),
          isFalse);
    });

    test('bajada de hace 30 s: fresca ⇒ sin pull', () {
      expect(
          syncEsFresca(ahora.subtract(const Duration(seconds: 30)),
              ahora,
              ventana: ventana),
          isTrue);
    });

    test('bajada de hace 61 s: vieja ⇒ pull', () {
      expect(
          syncEsFresca(ahora.subtract(const Duration(seconds: 61)),
              ahora,
              ventana: ventana),
          isFalse);
    });
  });
}
