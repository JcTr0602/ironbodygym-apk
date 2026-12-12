/// 1.50 A5a-34: el payload de op se acepta como Map o como
/// String JSON en diferencias de caja; lo ilegible da null
/// (y bitácora), no un descarte mudo por cast.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diferencias_caja.dart';

void main() {
  test('A5a-34: payload como Map se acepta tal cual', () {
    final p = payloadOpDiferencias({
      'op_uuid': 'u1',
      'tipo': 'liquidar_caja',
      'payload': {'liquidacion_id': 'L1'},
    });
    expect(p?['liquidacion_id'], 'L1');
  });

  test('A5a-34: payload como String JSON se decodifica', () {
    final p = payloadOpDiferencias({
      'op_uuid': 'u2',
      'tipo': 'liquidar_caja',
      'payload': '{"liquidacion_id":"L2"}',
    });
    expect(p?['liquidacion_id'], 'L2');
  });

  test('A5a-34: payload ilegible devuelve null', () {
    expect(
        payloadOpDiferencias({
          'op_uuid': 'u3',
          'tipo': 'liquidar_caja',
          'payload': 'no-es-json',
        }),
        isNull);
    expect(
        payloadOpDiferencias({
          'op_uuid': 'u4',
          'tipo': 'liquidar_caja',
          'payload': '[1,2]',
        }),
        isNull);
  });
}
