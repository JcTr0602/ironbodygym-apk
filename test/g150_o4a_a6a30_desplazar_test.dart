// 1.50 · A6a-30 — _desplazarASeccion lee «reducir movimiento»
// del contexto propio (no del de la sección, null cuando hay
// que construirla) y lo aplica a AMBOS ensureVisible.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _desplazarASeccion');
  final f = src.substring(ini, src.indexOf('Future<void> _cargar()', ini));

  test('la preferencia sale de MediaQuery.disableAnimationsOf(context)', () {
    expect(f, contains('MediaQuery.disableAnimationsOf(context)'));
    expect(f, isNot(contains('MediaQuery.of(ctxSeccion).disableAnimations')));
  });

  test('ambos ensureVisible usan la duración según la preferencia', () {
    expect(f, contains('reducirMovimiento ? Duration.zero : AppMovimiento.larga'));
    expect(f, contains('reducirMovimiento ? Duration.zero : AppMovimiento.media'));
  });
}
