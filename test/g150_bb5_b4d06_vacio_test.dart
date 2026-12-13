/// 1.50 (B4d-06) — test de criterio: el vacío de Actividad
/// nombra la búsqueda o el periodo y ofrece la acción
/// contextual; limpiar filtros ya no resetea la agrupación.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: vacío contextual + agrupación intacta', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains("'Borrar búsqueda'"), isTrue);
    expect(s.contains('void _borrarBusqueda()'), isTrue);
    final i = s.indexOf('void _limpiarFiltros()');
    final tramo = s.substring(i, i + 900);
    expect(tramo.contains("_agruparPor = 'dia';"), isFalse);
  });
}
