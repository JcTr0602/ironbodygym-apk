// 1.50 (B4d-13): la vista del entrenador (sin feed)
// lleva buscador LOCAL sobre sus propios pendientes;
// el feed global sigue sin buscador para él.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B4d-13 · cabecera sinFeed incluye el campo de búsqueda local', () {
    final src = File('lib/ui/actividad.dart').readAsStringSync();
    final i = src.indexOf('if (_sinFeed) {', src.indexOf('_cabecera'));
    final bloque = src.substring(i, i + 1400);
    expect(bloque.contains('_barraPendientesEntrenador()'), isTrue);
    expect(bloque.contains('_campoBusqueda()'), isTrue,
        reason: 'el buscador local debe ir en la cabecera sinFeed');
  });
}
