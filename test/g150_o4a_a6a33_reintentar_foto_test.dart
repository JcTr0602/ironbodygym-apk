// 1.50 · A6a-33 — _reintentarFoto: guarda de reentrada con
// finally, try/catch con aviso, y aviso también cuando el
// reencolado devuelve 0 filas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _reintentarFoto()');
  final f = src.substring(ini, src.indexOf('Future<void> _cambiarFoto()', ini));

  test('guarda con finally y captura con aviso', () {
    expect(f, contains('if (_reintentandoFoto) return;'));
    expect(f, contains('_reintentandoFoto = false;'));
    expect(f, contains("AppLog.error('ficha reintentar foto'"));
    expect(f, contains('No se pudo reintentar la subida de la foto.'));
  });

  test('el caso 0 filas avisa en vez de quedar inerte', () {
    expect(f, contains('No hay ninguna foto pendiente de reintentar.'));
  });
}
