// 1.50 · A6d-27 — dialogoAgregarTelefono guarda espejo +
// op en una transacción con captura y aviso: fuera el
// espejo suelto que el servidor nunca recibía.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/dialogo_telefono.dart').readAsStringSync();

  test('espejo y op comparten transacción y el fallo avisa', () {
    expect(src, contains('.updateMirrorTelefono(clienteId, tel, txn: txn);'));
    expect(src, contains("AppLog.error('telefono', 'guardar_telefono_fallo'"));
    expect(src, contains('No se pudo guardar el teléfono: '));
  });
}
