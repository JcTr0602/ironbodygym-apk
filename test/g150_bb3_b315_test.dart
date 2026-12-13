// 1.50 B3-15: el aviso de duplicado corre ANTES del
// preview y la recotización ya no abre un modal «El
// precio cambió»: el cambio viaja como aviso en
// payload['_avisos'] dentro del propio preview.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('orden del flujo: duplicado antes del preview, sin modal de precio',
      () {
    final s = File('lib/ui/preview_cobro.dart').readAsStringSync();
    final iDup = s.indexOf('final sigueCobro = await confirmarSiPareceDuplicado(');
    final iPreview = s.indexOf('await Navigator.of(context).push<String>(');
    expect(iDup, greaterThan(0));
    expect(iDup, lessThan(iPreview));
    // Una sola llamada al aviso de duplicado en el flujo.
    expect('confirmarSiPareceDuplicado('.allMatches(s).length, 1);
    // Sin el AlertDialog de recotización.
    expect(s, isNot(contains("title: const Text('El precio cambió')")));
    expect(s, contains("'El precio cambió mientras decidías: era '"));
    expect(s, contains("payload['_avisos'] = ["));
  });
}
