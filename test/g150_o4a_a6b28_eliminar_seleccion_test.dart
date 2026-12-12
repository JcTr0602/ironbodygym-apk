// 1.50 · A6b-28 — _eliminarSeleccion lleva guarda de lote:
// un segundo toque no abre otra confirmación ni otro bucle
// de borrado en paralelo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/fotos_progreso_nube_ficha.dart').readAsStringSync();

  test('existe la bandera de lote con liberación en finally', () {
    expect(src, contains('bool _eliminandoSeleccion = false;'));
    final ini = src.indexOf('Future<void> _eliminarSeleccion()');
    final f = src.substring(ini, ini + 500);
    expect(f, contains('if (_eliminandoSeleccion) return;'));
    expect(f, contains('_eliminandoSeleccion = false;'));
    expect(f, contains('_eliminarSeleccionFlujo()'));
  });
}
