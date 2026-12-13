// 1.50 B2b-10: medidas — carga visible con texto, vacío
// EstadoVacio de sección con acción condicionada y
// delta con unidad.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/medidas_cliente.dart').readAsStringSync();

  test('la carga se ve: spinner con «Cargando medidas…»', () {
    expect(s, contains("Text('Cargando medidas…',"));
  });

  test('vacío EstadoVacio sinMarco con acción solo si puede registrar', () {
    expect(s, contains('sinMarco: true,'));
    expect(
        s, contains("textoAccion: _puedeRegistrar ? 'Registrar medida' : null"));
    expect(s, contains('onAccion: _puedeRegistrar ? _registrar : null'));
    expect(s, isNot(contains("const Text('Sin medidas registradas todavía.'")));
  });

  test('el delta del chip lleva la unidad', () {
    expect(s, contains(r'${_fmtMedida(delta.abs())} $unidad'));
  });
}
