// 1.50 B7-10: sin conexión, el botón se apaga diciendo
// «Sin conexión», como la tarjeta en vivo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el botón lee enLinea y se rotula «Sin conexión»', () {
    final s = File('lib/ui/centro_sync.dart').readAsStringSync();
    expect(s, contains('SyncEngine.instance.currentStatus.enLinea'));
    expect(s, contains("? 'Sin conexión'"));
    expect(s, contains('(_sincronizando || sinConexion)'));
  });
}
