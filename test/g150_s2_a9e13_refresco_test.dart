// 1.50 A9e-13: vuelo único y plazo holgado en refrescoScopeIron.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  test('el plazo común es holgado (no el de una lectura suelta)', () {
    expect(kPlazoRefrescoScopeIron.inSeconds, greaterThanOrEqualTo(60));
  });
  test('la capa común deduplica por alcance y mapea el timeout a local', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('Future<ResultadoScopeDetallado?> refrescoScopeIron');
    final cuerpo = s.substring(i, i + 2200);
    expect(cuerpo, contains('_refrescosScopeEnVuelo'));
    expect(cuerpo, contains('refresco_scope_timeout'));
    expect(cuerpo, contains('.timeout(kPlazoRefrescoScopeIron)'));
  });
}
