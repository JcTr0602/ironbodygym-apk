// 1.50 · A6b-23 — historial/auditoría de ficha_acceso se
// sanitizan al cargar (solo mapas, con registro de descartes):
// build ya no castea elementos crudos.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_acceso.dart').readAsStringSync();

  test('las listas se guardan tipadas y sanitizadas', () {
    expect(src, contains('List<Map<String, dynamic>> _historial'));
    expect(src, contains('List<Map<String, dynamic>> _auditoria'));
    expect(src, contains('_listaMapasSanitizada(data['
        "'historial'], 'historial')"));
    expect(src, contains("_listaMapasSanitizada(data['auditoria'], 'auditoria')"));
    expect(src, contains('elementos no-Mapa descartados'));
  });

  test('build ya no castea elementos de las listas', () {
    expect(src, isNot(contains('(h as Map)')));
    expect(src, isNot(contains('(u as Map)')));
  });
}
