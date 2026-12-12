// 1.50 · A6c-35 — El refresco en modo independiente llama
// a _cargar (con su try/catch/finally), no directo a
// _cargarDatos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cuentas_por_cobrar.dart').readAsStringSync();

  test('RefrescoIron usa _cargar', () {
    expect(src, contains('RefrescoIron(onRefresh: _cargar, child: lista);'));
    expect(src, isNot(contains('RefrescoIron(onRefresh: _cargarDatos')));
  });
}
