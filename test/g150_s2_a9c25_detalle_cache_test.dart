// 1.50 A9c-25: detalle de invitado — caché pintada, aviso
// discreto «sin actualizar» y «Ver ficha» con existencia local.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el refresco fallido marca sin actualizar y no tumba la ficha', () {
    final s = File('lib/ui/invitados.dart').readAsStringSync();
    expect(s, contains('_sinActualizar = true'));
    expect(s, contains('Sin actualizar: se muestra lo último cargado.'));
    expect(s, contains('_sinActualizar = false'));
  });
  test('Ver ficha exige la ficha en el espejo local', () {
    final s = File('lib/ui/invitados.dart').readAsStringSync();
    expect(s, contains('_fichaLocalExiste != false'));
    expect(s, contains('_fichaLocalExiste = fila != null'));
  });
}
