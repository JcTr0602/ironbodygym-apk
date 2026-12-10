import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';

/// F1B-09: `incidencia_eventos_mirror` no hereda el watermark global.
void main() {
  test('incidencia_eventos_mirror fuera de la herencia global', () {
    expect(CatalogoEspejos.heredaGlobal('incidencia_eventos_mirror'), isFalse);
    expect(
        CatalogoEspejos.noHerederos.contains('incidencia_eventos_mirror'),
        isTrue);
  });

  test('el resto del catalogo conserva su clasificacion', () {
    expect(CatalogoEspejos.heredaGlobal('clientes'), isTrue);
    expect(CatalogoEspejos.heredaGlobal('incidencias_mirror'), isFalse);
    expect(CatalogoEspejos.heredaGlobal('servicio_botes'), isFalse);
  });
}
