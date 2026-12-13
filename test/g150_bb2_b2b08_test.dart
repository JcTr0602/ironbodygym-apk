// 1.50 B2b-08: pendientes ordenados por impacto y
// «Verificando acceso…» fuera del Wrap de chips.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha_que_falta.dart';

void main() {
  test('orden por impacto: teléfono → acceso → medición → foto', () {
    final r = pendientesDeFicha(
      tieneFoto: false,
      telefonoValido: false,
      tieneAccesoApp: false,
      ultimaMedicionEn: null,
      hoy: DateTime(2026, 12, 13),
    );
    expect(r, [
      PendienteFicha.telefonoInvalido,
      PendienteFicha.sinAccesoApp,
      PendienteFicha.sinMedicionReciente,
      PendienteFicha.sinFoto,
    ]);
  });

  test('«Verificando» es línea de estado fuera del Wrap', () {
    final s = File('lib/ui/ficha_que_falta.dart').readAsStringSync();
    final iVer = s.indexOf('Verificando acceso…');
    final iWrap = s.indexOf('Wrap(', iVer);
    expect(iVer, greaterThan(0));
    // La línea de estado se declara ANTES del Wrap de chips.
    expect(s.indexOf('LÍNEA DE'), lessThan(iWrap));
    expect(s, isNot(contains("label: Text('Verificando acceso…')")));
  });
}
