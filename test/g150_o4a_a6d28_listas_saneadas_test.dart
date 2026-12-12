// 1.50 · A6d-28 — Vista previa: _lista devuelve
// List<Map<String, dynamic>> saneada al cargar (mapaSeguro
// por elemento, no-mapas descartados con registro) y
// serieTendenciaVistaPrevia ya no castea en caliente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/vista_previa_cliente.dart';

void main() {
  final src = File('lib/ui/vista_previa_cliente.dart').readAsStringSync();

  test('fuente: _lista sanea y tipa', () {
    expect(src,
        contains('List<Map<String, dynamic>> _lista(String clave) {'));
    expect(src, contains('saneada.add(mapaSeguro(e));'));
    expect(src, contains("'lista_elementos_descartados'"));
  });

  test('la serie sigue funcionando con mapas tipados', () {
    final mediciones = <Map<String, dynamic>>[
      {'peso_kg': 82.5},
      {'peso_kg': 84.0},
      {'peso_kg': 'no-num'},
    ];
    expect(serieTendenciaVistaPrevia(mediciones, 'peso_kg'), [84.0, 82.5]);
  });
}
