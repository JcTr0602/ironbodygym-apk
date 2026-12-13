// 1.50 A8e-13: el historial trae suplementos/clientes por IDs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la carga usa mirrorPorIds con los IDs referenciados', () {
    final s = File('lib/ui/historial_ventas.dart').readAsStringSync();
    final i = s.indexOf('Future<void> _cargarDatos()');
    final cuerpo = s.substring(i, i + 4500);
    expect(cuerpo, contains("mirrorPorIds('suplementos'"));
    expect(cuerpo, contains("mirrorPorIds('clientes'"));
    expect(cuerpo, isNot(contains("allMirror('suplementos')")));
    expect(cuerpo, isNot(contains("allMirror('clientes')")));
    // Las ventas sí se cargan completas (búsqueda y totales).
    expect(cuerpo, contains("allMirror('ventas_suplementos')"));
  });
}
