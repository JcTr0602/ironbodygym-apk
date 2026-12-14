// 1.50 (B10c-01, CONFIRMADA) — la tira de salud de
// Home garantiza 48 dp y pierde su parámetro muerto.
// Test de fuente (patrón BB-1 para métodos privados de
// Home: el harness no puede bombear la pantalla con su
// estado cargado — límite documentado en
// banco_widget_test).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();
  final ini = s.indexOf('Widget _tiraAvisoSync(');
  final tira = s.substring(ini, s.indexOf('void _abrirBuzon', ini) > ini
      ? ini + 3200
      : ini + 3200);

  test('B10c-01: la tira garantiza minHeight 48', () {
    expect(tira, contains('BoxConstraints(minHeight: 48)'));
  });

  test('B10c-01: onCerrar (parámetro muerto) ya no existe', () {
    // (El comentario de la pieza lo nombra; lo que no
    // puede quedar es el parámetro ni su botón.)
    expect(s, isNot(contains('VoidCallback? onCerrar')));
    expect(tira, isNot(contains('onPressed: onCerrar')));
    // Ni su botón anidado de 32×32.
    expect(tira, isNot(contains('minWidth: 32, minHeight: 32')));
  });
}
