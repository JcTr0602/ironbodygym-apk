// 1.50 · A6a-27 — eliminar/cambiar foto: la cola manda. La UI
// solo se mueve tras encolar con éxito; el fallo de cola se
// captura, se registra y se anuncia (sin foto «eliminada» que
// resucita).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('eliminar: queueOp precede al setState que quita la foto', () {
    final ini = src.indexOf('Future<void> _eliminarFotoFlujo');
    final f = src.substring(ini, src.indexOf('_reintentarFoto', ini));
    final iOp = f.indexOf("tipo: 'eliminar_foto'");
    final iSet = f.indexOf('_foto = null;');
    expect(iOp, greaterThanOrEqualTo(0));
    expect(iSet, greaterThan(iOp));
    expect(f, contains("AppLog.error('ficha eliminar foto (encolar)'"));
  });

  test('cambiar: encolarFoto va envuelto con captura y aviso', () {
    final ini = src.indexOf('Future<void> _cambiarFotoFlujo');
    final f = src.substring(ini, src.indexOf('_renovar()', ini));
    expect(f, contains('encolarFoto('));
    expect(f, contains("AppLog.error('ficha cambiar foto (encolar)'"));
    expect(f, contains('No se pudo guardar la foto'));
  });
}
