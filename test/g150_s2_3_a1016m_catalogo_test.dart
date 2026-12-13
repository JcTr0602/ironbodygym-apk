// 1.50 S2-3 (A10-16·m): conceder premios es fail-closed
// ante catálogo no válido o vacío — error y reintento,
// sin fallback económico ni diálogo sobre vacío.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-16·m · vía de concesión valida el catálogo', () {
    final src =
        File('lib/ui/panel_premios_clientes.dart').readAsStringSync();
    expect(src.contains('respuesta no válida para conceder'), isTrue);
    expect(src.contains("res['items'] is! List"), isTrue);
    expect(src.contains('El catálogo de premios llegó vacío'), isTrue);
    expect(src.contains('No se pudo cargar el catálogo de premios.'),
        isTrue);
  });
}
