// 1.50 · A6b-21 — ficha_acceso: _cargar lleva token de
// generación (la carga antigua no pisa a la nueva) y
// _refrescarTodo comprueba mounted tras el await de caché.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_acceso.dart').readAsStringSync();

  test('la carga captura generación y la valida al pintar', () {
    expect(src, contains('int _cargaGen = 0;'));
    expect(src, contains('final gen = ++_cargaGen;'));
    expect(src, contains('if (mounted && gen == _cargaGen) {'));
  });

  test('_refrescarTodo guarda mounted entre caché y carga', () {
    final ini = src.indexOf('Future<void> _refrescarTodo()');
    final f = src.substring(ini, ini + 400);
    final iCache = f.indexOf('AccesoAppCache.instance.cargar()');
    final iMounted = f.indexOf('if (!mounted) return;');
    final iCargar = f.indexOf('await _cargar();');
    expect(iMounted, greaterThan(iCache));
    expect(iCargar, greaterThan(iMounted));
  });
}
