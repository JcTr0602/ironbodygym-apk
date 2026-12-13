/// A10-27·a (Gestión 1.50) — `AccesoCliente.fromJson`:
/// los contadores (intentos_fallidos, total_accesos,
/// token_version) se parsean con la misma tolerancia que
/// cliente_id: un contador en texto numérico ya no tumba
/// la fila (antes el cast `as num?` lanzaba y la fila
/// desaparecía del panel del dueño vía intentarDesdeJson).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';

void main() {
  test('A10-27·a · contadores en texto numérico se leen, no se pierde la fila',
      () {
    final a = AccesoCliente.intentarDesdeJson(const {
      'cliente_id': 7,
      'nombre': 'Prueba',
      'intentos_fallidos': '3',
      'total_accesos': '42',
      'token_version': '5',
    });
    expect(a, isNotNull);
    expect(a!.intentosFallidos, 3);
    expect(a.totalAccesos, 42);
    expect(a.tokenVersion, 5);
  });

  test('A10-27·a · contadores numéricos y ausentes: camino feliz intacto',
      () {
    final a = AccesoCliente.fromJson(const {
      'cliente_id': 7,
      'intentos_fallidos': 2,
      'total_accesos': 9.0,
    });
    expect(a.intentosFallidos, 2);
    expect(a.totalAccesos, 9);
    expect(a.tokenVersion, 1); // defecto sin cambios
    final b = AccesoCliente.fromJson(const {'cliente_id': 7});
    expect(b.intentosFallidos, 0);
    expect(b.totalAccesos, 0);
  });

  test('A10-27·a · contador ilegible cae al defecto, no lanza', () {
    final a = AccesoCliente.fromJson(const {
      'cliente_id': 7,
      'intentos_fallidos': 'x',
      'token_version': true,
    });
    expect(a.intentosFallidos, 0);
    expect(a.tokenVersion, 1);
  });
}
