// 1.50 S2-4 (A10-25·i): guarda síncrona anti-doble-toque en
// las mutaciones de Bandeja; el archivado local no se bloquea
// sin red (queda «pendiente de sincronizar»).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-25·i · _mutar toma la guarda antes de await y la suelta en finally',
      () {
    final src = File('lib/ui/bandeja.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _mutar(');
    final tramo = src.substring(i, i + 500);
    expect(tramo.contains('if (_mutando) return;'), isTrue);
    expect(tramo.contains('_mutando = true;'), isTrue);
    expect(tramo.indexOf('_mutando = true;'),
        lessThan(tramo.indexOf('await op();')));
    expect(tramo.contains('finally'), isTrue);
    expect(src.contains('Se subirá al sincronizar'), isTrue);
  });
}
