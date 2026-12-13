// 1.50 B3-18: el recibo afirma el guardado local según
// las banderas vivas (en cola → «se subirá solo»; ya
// subido → se dice; sin comprobar → se dice).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

void main() {
  test('textoGuardadoLocalConfirmacion por banderas', () {
    expect(
        textoGuardadoLocalConfirmacion(
            yaSubio: false, sinComprobar: false),
        'Guardado en este teléfono · se subirá solo.');
    expect(
        textoGuardadoLocalConfirmacion(
            yaSubio: true, sinComprobar: false),
        'Guardado en este teléfono y ya subido.');
    expect(
        textoGuardadoLocalConfirmacion(
            yaSubio: false, sinComprobar: true),
        contains('no se pudo comprobar'));
  });
}
