/// 1.50 A5a-24: la validación completa del otorgamiento de
/// tarifa especial vive en el motor (función pura), no solo
/// en la UI.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tarifa_especial.dart';

void _ok({
  String nombre = 'Especial',
  double? ef = 1000,
  double? tr,
  String periodo = 'mensual',
  String desde = '2026-12-01',
  String? hasta,
  String motivo = 'motivo',
}) =>
    validarOtorgamientoTarifaEspecial(
      nombre: nombre,
      montoEfectivo: ef,
      montoTransferencia: tr,
      periodo: periodo,
      desde: desde,
      hasta: hasta,
      motivo: motivo,
    );

void main() {
  test('A5a-24: otorgamiento válido no lanza', () {
    expect(() => _ok(), returnsNormally);
    expect(() => _ok(hasta: '2026-12-31'), returnsNormally);
  });

  test('A5a-24: ambos montos ausentes se rechaza', () {
    expect(() => _ok(ef: null, tr: null), throwsArgumentError);
  });

  test('A5a-24: periodo inválido se rechaza', () {
    expect(() => _ok(periodo: 'anual'), throwsArgumentError);
  });

  test('A5a-24: fechas invertidas se rechazan', () {
    expect(() => _ok(hasta: '2026-11-01'), throwsArgumentError);
  });

  test('A5a-24: nombre o motivo vacíos se rechazan', () {
    expect(() => _ok(nombre: '  '), throwsArgumentError);
    expect(() => _ok(motivo: ''), throwsArgumentError);
  });
}
