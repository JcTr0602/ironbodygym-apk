// 1.50 S2-3 (A10-14·l): timeout largo y configurable del
// alcance; al vencer se conserva el alcance previo y se
// ofrece reintentar, sin ponerlo a cero.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

void main() {
  test('A10-14·l · timeout configurable de 25 s', () {
    expect(kTimeoutAlcanceAnuncio, const Duration(seconds: 25));
    final src = File('lib/ui/panel_anuncios.dart').readAsStringSync();
    expect(src.contains('.timeout(kTimeoutAlcanceAnuncio)'), isTrue);
    expect(src.contains('_alcanceSinActualizar = true;'), isTrue);
    // En la rama de timeout NO se anula el alcance.
    final i = src.indexOf('on TimeoutException');
    final tramo = src.substring(i, i + 500);
    expect(tramo.contains('_alcance = null'), isFalse);
  });
}
