// 1.50 · A6b-33 — fotoRecuperadaEsDeEsteFlujo es fail-closed:
// con flujo declarado y contexto ausente NO se acepta la
// foto recuperada; sin flujo declarado (legado) se acepta.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/foto_elegir.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('sin contexto y con flujo declarado: rechazada', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await fotoRecuperadaEsDeEsteFlujo('ficha_cliente', '7'),
        isFalse);
  });

  test('sin flujo declarado: aceptada (legado)', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await fotoRecuperadaEsDeEsteFlujo(null, null), isTrue);
  });

  test('con contexto del mismo flujo: aceptada; de otro: rechazada',
      () async {
    SharedPreferences.setMockInitialValues({});
    await registrarContextoFoto(flujo: 'ficha_cliente', entidadId: '7');
    expect(await fotoRecuperadaEsDeEsteFlujo('ficha_cliente', '7'),
        isTrue);
    expect(await fotoRecuperadaEsDeEsteFlujo('inscribir', '7'),
        isFalse);
    await limpiarContextoFoto();
  });

  test('la fuente ya no devuelve true con ctx null y flujo declarado',
      () {
    final src = File('lib/ui/foto_elegir.dart').readAsStringSync();
    final ini = src.indexOf('Future<bool> fotoRecuperadaEsDeEsteFlujo');
    final f = src.substring(ini, ini + 500);
    expect(f, contains('if (ctx == null) return false;'));
  });
}
