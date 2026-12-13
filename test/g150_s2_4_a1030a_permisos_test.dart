// 1.50 S2-4 (A10-30·a): esDueno migrado a AuthService.isOwner
// en ambas pantallas; getters muertos fuera de la legacy.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-30·a · migración y borrado de getters muertos', () {
    for (final f in [
      'lib/ui/venta_suplemento.dart',
      'lib/ui/detalle_suplemento.dart',
    ]) {
      final src = File(f).readAsStringSync();
      expect(src.contains('_permisos.esDueno'), isFalse, reason: f);
      expect(src.contains('AuthService().isOwner'), isTrue, reason: f);
      expect(src.contains("import '../permisos.dart';"), isFalse,
          reason: f);
    }
    final legacy = File('lib/permisos.dart').readAsStringSync();
    expect(legacy.contains('bool get esEntrenador'), isFalse);
    expect(legacy.contains('bool get cobrar'), isFalse);
    expect(legacy.contains('bool get inscribir'), isFalse);
    expect(legacy.contains('bool get esDueno'), isTrue);
  });
}
