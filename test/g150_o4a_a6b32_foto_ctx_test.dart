// 1.50 · A6b-32 — el contexto de foto se guarda en UNA clave
// atómica (lectura retrocompatible con las legadas) y se
// limpia ANTES de soltar la guarda _elegirFotoEnCurso en
// ambos flujos.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/foto_elegir.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final src = File('lib/ui/foto_elegir.dart').readAsStringSync();

  test('la guarda se suelta después de limpiar en ambos finally', () {
    var limpias = 0;
    var sueltas = 0;
    for (final l in src.split('\n')) {
      if (l.contains('await limpiarContextoFoto()') &&
          !l.trim().startsWith('//')) {
        limpias++;
      }
      if (l.contains('_elegirFotoEnCurso = false;')) sueltas++;
    }
    expect(limpias, greaterThanOrEqualTo(2));
    expect(sueltas, greaterThanOrEqualTo(2));
    // En cada finally, la limpieza precede a la liberación:
    final iLimpia = src.lastIndexOf('await limpiarContextoFoto();');
    final iSuelta = src.lastIndexOf('_elegirFotoEnCurso = false;');
    expect(iSuelta, greaterThan(iLimpia));
  });

  test('contexto en clave única con lectura legada de respaldo', () async {
    SharedPreferences.setMockInitialValues({});
    await registrarContextoFoto(flujo: 'ficha_cliente', entidadId: '7');
    final prefs = await SharedPreferences.getInstance();
    final unico = prefs.getString('foto_ctx_unico_v2');
    expect(unico, isNotNull);
    final m = jsonDecode(unico!) as Map<String, dynamic>;
    expect(m['flujo'], 'ficha_cliente');
    expect(m['entidad'], '7');
    final ctx = await leerContextoFoto();
    expect(ctx?.flujo, 'ficha_cliente');
    expect(ctx?.entidadId, '7');
    // Respaldo legado: solo las claves viejas también leen.
    await limpiarContextoFoto();
    await prefs.setString('foto_ctx_flujo_v1', 'inscribir');
    final ctxLegado = await leerContextoFoto();
    expect(ctxLegado?.flujo, 'inscribir');
    await limpiarContextoFoto();
    expect(await leerContextoFoto(), isNull);
  });
}
