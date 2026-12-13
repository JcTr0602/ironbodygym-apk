// 1.50 S2-4 (A10-24·a): la foto legada sin sello no renueva su
// ventana en cada carga: un único ancla de migración persistida.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-24·a · ancla única de migración, sin sello «ahora»', () {
    final src = File('lib/permisos_entrenador.dart').readAsStringSync();
    expect(src.contains('_kPrefsMigracion'), isTrue);
    expect(src.contains('cache_permisos_migracion_epoch@'), isTrue);
    // La adopción legada ya NO escribe el sello de refresco.
    final adopcion = src.substring(
        src.indexOf('F1F-17 + A10-24'), src.indexOf('// 2. Intentar refrescar'));
    expect(adopcion.contains('prefs.setInt(_kPrefsRefresco'), isFalse);
    expect(adopcion.contains('prefs.setInt(_kPrefsMigracion, ancla)'), isTrue);
    expect(src.contains('fotoLegadaEnMigracion'), isTrue);
  });
}
