/// 1.50 (B4d-08) — test de criterio: el reintento del error
/// de Actividad sincroniza (no solo relee lo local) y hay
/// estado «en curso» en el vacío/error al sincronizar.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: reintento unificado en _sincronizar', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('onReintentar: _sincronizar'), isTrue);
    expect(s.contains('(_cargando || _subiendoAhora) && _items.isEmpty'),
        isTrue);
    expect(s.contains('onReintentar: _cargar,'), isFalse);
  });
}
