/// ANUNCIOS P-03 — modo de versión «mayor o igual» en el
/// modelo de Gestión: parseAnunciosAdmin lo conserva (un
/// modo desconocido se leía como 'todas') y
/// audienciaTexto lo describe.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';

import 'anuncios_harness.dart';

void main() {
  test('P-03 · parse conserva mayor_o_igual y su versión', () {
    final lista = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(versionModo: 'mayor_o_igual', version: '1.0'),
      ],
    });
    expect(lista.single.audienciaVersionModo, 'mayor_o_igual');
    expect(lista.single.audienciaVersion, '1.0');
  });

  test('P-03 · audienciaTexto describe mayor_o_igual', () {
    final lista = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [
        filaAnuncio(versionModo: 'mayor_o_igual', version: '1.0'),
      ],
    });
    expect(lista.single.audienciaTexto,
        'Todos (clientes e invitados) · versión 1.0 o posteriores');
  });

  test('P-03 · un modo realmente desconocido sigue cayendo a todas', () {
    final lista = parseAnunciosAdmin({
      'ok': true,
      'anuncios': [filaAnuncio(versionModo: 'inventado')],
    });
    expect(lista.single.audienciaVersionModo, 'todas');
  });
}
