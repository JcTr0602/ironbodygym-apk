// 1.50 B7-08: el aviso de recarga fallida trae botón y la
// hora de la foto no se duplica.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('aviso con Reintentar de 48 y foto solo sin error', () {
    final s = File('lib/ui/salud_sync_screen.dart').readAsStringSync();
    expect(s, isNot(contains("'. Tira para reintentar.'")));
    expect(s, contains("child: const Text('Reintentar')"));
    expect(s, contains('if (d.cargadoEn != null && !_errorCarga)'));
  });
}
