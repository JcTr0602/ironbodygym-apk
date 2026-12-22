// 1.50 S2-4 (A10-30·i): con una confirmación pendiente, el
// segundo toque en WhatsApp se ignora y no la sobrescribe.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-30·i · guarda de confirmación pendiente en _abrirWhatsapp', () {
    final src = File('lib/ui/bandeja_whatsapp.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _abrirWhatsapp(');
    final tramo = src.substring(i, i + 1200);
    expect(tramo.contains('if (_confirmarAlVolver != null)'), isTrue);
    expect(tramo.contains('Hay un envío anterior por confirmar'), isTrue);
    // La guarda va ANTES de asignar la confirmación nueva
    // (comparación DENTRO del tramo: el archivo tiene otro
    // sitio de asignación de _confirmarAlVolver fuera de
    // esta función desde la 1.53).
    expect(tramo.indexOf('Hay un envío anterior por confirmar'),
        lessThan(tramo.indexOf('_confirmarAlVolver = a;')));
  });
}
