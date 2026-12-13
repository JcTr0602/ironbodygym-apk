// 1.50 S2-4 (A10-35·g): el run() de resincronizar fotos se
// espera con try/catch/finally y guarda mounted.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-35·g · run esperado, tarjeta cerrada en finally', () {
    final src = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(src.contains('await SyncEngine.instance.run();'), isTrue);
    expect(src.contains('if (n > 0) SyncEngine.instance.run();'), isFalse);
    expect(src.contains('resync_fotos_run_fallo'), isTrue);
    final i = src.indexOf('await SyncEngine.instance.run();');
    final tramo = src.substring(i, i + 800);
    expect(tramo.contains('finally'), isTrue);
    expect(tramo.contains('_resyncEnSeguimiento = null'), isTrue);
  });
}
