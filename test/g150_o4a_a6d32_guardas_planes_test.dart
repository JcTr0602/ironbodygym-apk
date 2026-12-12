// 1.50 · A6d-32 — _pedirIa/_reenviarAviso/_abrirReal de
// Planes pendientes toman su guarda ANTES del primer
// await (vía _conGuardaAccion) y la liberan en finally.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/planes_pendientes.dart').readAsStringSync();

  test('las tres acciones pasan por la guarda con finally', () {
    expect(src, contains('final Set<String> _accionesEnCurso = {};'));
    expect(src, contains("if (!_accionesEnCurso.add(clave)) return;"));
    expect(src, contains('_accionesEnCurso.remove(clave);'));
    expect(src, contains("_conGuardaAccion('abrir:\${s.id}'"));
    expect(src, contains("_conGuardaAccion('aviso:\${s.id}'"));
    expect(src, contains("_conGuardaAccion('ia:\${s.id}'"));
  });
}
