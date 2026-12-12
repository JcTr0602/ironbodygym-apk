// 1.50 · A6a-31 — la vista protegida y «cliente no encontrado»
// son desplazables: con fuente grande o pantalla baja ya no
// desbordan, conservando el centrado en pantallas altas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('la vista protegida usa scroll con alto mínimo (centrado)', () {
    final ini = src.indexOf('if (c != null && esVistaProtegida(c)) {');
    final f = src.substring(ini, ini + 1600);
    expect(f, contains('SingleChildScrollView'));
    expect(f, contains('BoxConstraints(minHeight: consProt.maxHeight)'));
  });

  test('«no encontrado» va dentro de un SingleChildScrollView', () {
    final ini = src.indexOf('Widget _clienteNoEncontrado()');
    final f = src.substring(ini, ini + 900);
    expect(f, contains('SingleChildScrollView'));
    expect(f, contains('Este cliente ya no está en este teléfono'));
  });
}
