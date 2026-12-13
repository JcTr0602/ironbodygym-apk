// 1.50 B2a-06: la banda no se pliega en error, teléfono
// en la barra compacta, reintento de foto plegado y el
// estado con textoEstadoLlanoFicha().
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('la banda sobrevive al pliegue cuando la sync está en error', () {
    expect(s, contains('if (_cabeceraCompacta && !enError)'));
    expect(s, contains('VarianteBanner.error'));
  });

  test('la barra compacta lleva teléfono y estado en llano único', () {
    expect(s, contains('String? telefonoTexto,'));
    expect(s, contains('telefonoTexto:'));
    expect(s, contains("_telefonoEfectivoVisible(\n"));
    expect(
        s,
        contains('final textoEstadoBarra = textoEstadoLlanoFicha('));
    expect(s, isNot(contains("? 'Congelado'\n            : dias == null")));
  });

  test('el reintento de foto vive también en la barra compacta', () {
    expect(s, contains("if (_estadoFoto == 'error')"));
    expect(s, contains("tooltip: 'Reintentar foto',"));
    expect(s, contains('onPressed: _reintentarFoto,'));
  });
}
