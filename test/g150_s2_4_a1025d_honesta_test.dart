// 1.50 S2-4 (A10-25·d): en Buscar, el aviso se marca visto tras
// mostrarlo y las preferencias se persisten con confirmación.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-25·d · mostrar antes de marcar; setMeta confirmado', () {
    final src = File('lib/ui/buscar.dart').readAsStringSync();
    final i = src.indexOf('_mostrarAvisoSwipe = true');
    final j = src.indexOf("setMeta('aviso_swipe_visto', '1')");
    expect(i, greaterThan(0));
    expect(j, greaterThan(i));
    expect(src.contains('_guardarMetaBuscar'), isTrue);
    expect(src.contains("setMeta('buscar_orden', v);"), isFalse);
  });
}
