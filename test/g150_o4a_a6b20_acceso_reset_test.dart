// 1.50 · A6b-20 — FilaPlusResidualFicha y SeccionAccesoAppFicha
// resetean al cambiar clienteId (didUpdateWidget): el Plus/PIN
// del cliente anterior no se queda en la ficha equivocada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_acceso_app.dart').readAsStringSync();

  test('ambas secciones implementan didUpdateWidget con reset', () {
    expect(src, contains('void didUpdateWidget(FilaPlusResidualFicha oldWidget)'));
    expect(src, contains('void didUpdateWidget(SeccionAccesoAppFicha oldWidget)'));
    expect(src, contains('_plus = null;'));
    expect(src, contains('_conversionPendiente = false;'));
    expect(src, contains('_recienGenerado = false;'));
  });

  test('la consulta del Plus lleva guarda de generación y cliente', () {
    expect(src, contains('final gen = ++_consultaGen;'));
    expect(src, contains('if (!vigente()) return;'));
  });
}
