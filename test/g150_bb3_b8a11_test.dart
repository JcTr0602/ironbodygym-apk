// 1.50 B8a-11: el tooltip del botón del menú de la
// cabecera es «Perfil y sistema» (el menú contiene
// sistema, no solo el perfil). Las duplicaciones del
// menú (Actualizaciones, Modo Sol) son deliberadas y
// no se tocan.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el tooltip del menú es Perfil y sistema', () {
    final s = File('lib/ui/marco.dart').readAsStringSync();
    expect(s, contains("tooltip: 'Perfil y sistema',"));
    expect(s, isNot(contains("tooltip: 'Mi perfil',")));
  });
}
