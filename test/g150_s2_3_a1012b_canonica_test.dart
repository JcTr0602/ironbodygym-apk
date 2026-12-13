// 1.50 S2-3 (A10-12·b): la función canónica única es la
// de Comunidad (descarta combinantes U+0300–U+036F) y los
// 7 sitios de búsqueda/comparación delegan en ella.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_wa_modelo.dart';
import 'package:ironbody_gym/gympedia_validacion.dart';

void main() {
  test('los sitios delegan en plegarTextoBusqueda', () {
    for (final f in [
      'lib/comunidad_panel.dart',
      'lib/avisos_wa_modelo.dart',
      'lib/guia_validacion.dart',
      'lib/gympedia_validacion.dart',
      'lib/ui/editor_rutinas_gym.dart',
      'lib/ui/guia_lista.dart',
    ]) {
      expect(File(f).readAsStringSync().contains('plegarTextoBusqueda'),
          isTrue, reason: f);
    }
  });

  test('descompuesto encuentra igual que compuesto', () {
    final descompuesto = 'José';
    expect(sinAcentosBusquedaWa(descompuesto), 'jose');
    expect(
        GympediaValidacion.coincideBusqueda(
            {'titulo': descompuesto, 'categoria': 'x'}, 'jose'),
        isTrue);
  });
}
