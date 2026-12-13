/// 1.50 (B4a-10, MATIZADA): los nombres cortos del orden
/// vigente que ahora se pintan junto a su control en
/// Listas y en Buscar. (La matización de la pieza queda
/// respetada: «Vencimiento» y «Días restantes» NO se
/// fusionan — ordenan distinto en filas sin fecha.)
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/listas.dart';

void main() {
  test('etiquetas de orden de Listas', () {
    expect(etiquetaOrdenListas('nombre'), 'Nombre');
    expect(etiquetaOrdenListas('vencimiento'), 'Vencimiento');
    expect(etiquetaOrdenListas('dias'), 'Días restantes');
  });

  test('etiquetas de orden de Buscar', () {
    expect(etiquetaOrdenBuscar('nombre'), 'Nombre');
    expect(etiquetaOrdenBuscar('venceAntes'), 'Vence antes');
    expect(etiquetaOrdenBuscar('vencidosPrimero'), 'Vencidos primero');
    expect(etiquetaOrdenBuscar('recientes'), 'Recientes');
  });
}
