// 1.50 S2-4 (A10-25·b): entrenadoresBandeja usa la regla
// explícita revocar-only, igual que la puerta de acceso.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bandeja.dart';

Map<String, dynamic> op(String tid, String? accion) => {
      'tipo': kTipoOpPermisoBandeja,
      'payload': jsonEncode({'telegram_id': tid, 'accion': accion}),
    };

void main() {
  test('A10-25·b · solo revocar quita el permiso', () {
    final espejo = [
      {'telegram_id': 7},
      {'telegram_id': 8},
    ];
    expect(
        conjuntoPermisosBandeja(permisosEspejo: espejo, opsPendientes: [
          op('7', 'revocar'),
        ]),
        {'8'});
    // Una acción desconocida o ausente NO revoca.
    expect(
        conjuntoPermisosBandeja(permisosEspejo: espejo, opsPendientes: [
          op('7', 'otra'),
          op('8', null),
        ]),
        {'7', '8'});
    expect(
        conjuntoPermisosBandeja(permisosEspejo: const [], opsPendientes: [
          op('9', 'otorgar'),
        ]),
        {'9'});
  });
}
