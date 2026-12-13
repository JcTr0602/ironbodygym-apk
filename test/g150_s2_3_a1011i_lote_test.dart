// 1.50 S2-3 (A10-11·i): un solo predicado del lote
// WhatsApp (_esPendienteLote, el del envío real) alimenta
// _siguienteLote, el contador y la pasada guiada.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-11·i · predicado canónico único del lote', () {
    final src = File('lib/ui/bandeja_whatsapp.dart').readAsStringSync();
    expect(src.contains('bool _esPendienteLote('), isTrue);
    expect(src.contains('int _pendientesLote() => _pendientesDeLote().length;'), isTrue);
    expect(src.contains('ordenarAvisosPasada(_pendientesDeLote())'), isTrue);
    // El predicado inline no debe reaparecer duplicado.
    expect('if (_enviadoSistema(a)) return false;'
        .allMatches(src)
        .length, 1);
  });
}
