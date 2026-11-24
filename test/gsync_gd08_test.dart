/// Test 1.39 (Argón GSYNC-PANTALLA GD-08) — una sola
/// barra de progreso y cero espaciadores muertos en el
/// pliegue.
///
/// Al sincronizar se pintaban DOS barras: la
/// determinista del héroe y una indeterminada bajo el
/// BotonPrimario. Y el pliegue llevaba SizedBox de 16
/// fuera de los if de sus bloques (48 px muertos al pie
/// cuando no había bloque que separar; GD-03 ya había
/// absorbido una de las zonas al mover la bajada y la
/// banda fuera, GD-08 cierra las dos restantes).
///
/// Cazador de fuente (precedente: ui136_11_dialogos):
/// la pantalla en reposo no puede mostrar el estado
/// «sincronizando» sin una corrida real, así que la
/// unicidad de la barra se afirma sobre el árbol de
/// widgets declarado: un solo LinearProgressIndicator
/// en cola.dart, y es el determinista (con value:).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GD-08: progreso único en la Cola', () {
    final fuente = File('lib/ui/cola.dart').readAsStringSync();

    test('un solo LinearProgressIndicator en la pantalla', () {
      final n = 'LinearProgressIndicator('.allMatches(fuente).length;
      expect(n, 1,
          reason: 'la barra indeterminada bajo el botón '
              'salió; queda solo la del héroe');
    });

    test('la barra que queda es la determinista (con value:)', () {
      final i = fuente.indexOf('LinearProgressIndicator(');
      final trozo = fuente.substring(i, i + 400);
      expect(trozo.contains('value:'), isTrue,
          reason: 'la barra superviviente es la que '
              'lleva el avance real de la corrida');
    });

    test('el mensaje de progreso sigue bajo el botón', () {
      expect(fuente.contains('_progresoSync!.mensaje'), isTrue,
          reason: 'bajo el botón queda el mensaje de la '
              'corrida, sin la segunda barra');
    });
  });
}
