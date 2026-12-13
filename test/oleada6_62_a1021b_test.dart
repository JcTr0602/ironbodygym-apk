/// Oleada 6-2 · A10-21·b — una variable permitida sin dato
/// queda literal, se reporta en sinDato y bloquea el envío.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plantilla_mensaje.dart';

void main() {
  test('A10-21·b · permitida sin dato bloquea', () {
    final r = renderPlantilla(
        'Hola {{nombre}}, debes {{monto_a_pagar_vigente}}',
        {'nombre': 'Ana'});
    expect(r.texto, contains('Ana'));
    expect(r.texto, contains('{{monto_a_pagar_vigente}}'));
    expect(r.sinDato, ['monto_a_pagar_vigente']);
    final bloqueos = bloqueosEnvioPlantilla(
        render: r, cuerpo: 'Hola {{nombre}}');
    expect(bloqueos, hasLength(1));
    expect(bloqueos.single, contains('sin dato'));
  });

  test('A10-21·b · con todos los datos no bloquea por sinDato', () {
    final r = renderPlantilla('Hola {{nombre}}', {'nombre': 'Ana'});
    expect(r.sinDato, isEmpty);
    expect(bloqueosEnvioPlantilla(render: r, cuerpo: 'Hola {{nombre}}'),
        isEmpty);
  });
}
