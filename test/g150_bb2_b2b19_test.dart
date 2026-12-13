// 1.50 B2b-19: marcas — una línea de contexto, consecuencia
// en el diálogo, carga nombrada y «Verificar» FilledButton.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_marcas.dart').readAsStringSync();

  test('contexto de una línea y consecuencia en el diálogo', () {
    expect(s, contains("'Las marcas que registra en su app de Clientes.'"));
    expect(s, isNot(contains("'Las marcas que registra en su app de Clientes. '")));
    final iDialogo = s.indexOf("titulo: 'Verificar marca'");
    final iCons = s.indexOf('Deja registrado quién la avaló');
    expect(iCons, greaterThan(iDialogo));
  });

  test('carga «Cargando marcas…» y Verificar como FilledButton', () {
    expect(s, contains("texto: 'Cargando marcas…'"));
    expect(s, contains('FilledButton.icon('));
    expect(s, isNot(contains("texto: 'Marcas: verificando…'")));
  });
}
