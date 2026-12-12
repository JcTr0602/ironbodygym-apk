// 1.50 · A6a-21 — _fotoGen se invalida al inicio de
// _cargarInterno: ninguna descarga de una carga anterior puede
// pintar sobre la nueva, ni siquiera si la nueva oculta la foto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _cargarInterno');
  final cargar = src.substring(ini, src.indexOf('_fotoCargaSegundoPlano', ini));

  test('el ++_fotoGen ocurre junto al ++_cargaGen, antes de los awaits', () {
    final iCargaGen = cargar.indexOf('final gen = ++_cargaGen;');
    final iFotoGen = cargar.indexOf('_fotoGen++;');
    final iPrimerAwait = cargar.indexOf('await clientePorId');
    expect(iFotoGen, greaterThan(iCargaGen));
    expect(iFotoGen, lessThan(iPrimerAwait));
  });
}
