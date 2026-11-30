/// YUNQUE 1.40 · S-1 — el móvil local con separador y sin
/// prefijo de país también se enmascara antes de Crashlytics.
///
/// La sospecha del Yunque (clúster D): `sanitizarParaCrash`
/// cazaba el móvil local contiguo (58191577) y el
/// internacional con prefijo (53 5819 1577), pero NO la
/// forma local con espacio o guion tras el cuarto dígito
/// («5819 1577»), que viajaba en claro si un error o una
/// pila la contenía. El saneamiento anti-PII es compuerta
/// dura de la casa (debate Firebase): toda forma razonable
/// de escribir el teléfono queda enmascarada.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/crash_report.dart';

void main() {
  test('S-1: móvil local con separador se enmascara', () {
    expect(CrashReport.sanitizarParaCrash('fallo con 5819 1577'),
        'fallo con [telefono]');
    expect(CrashReport.sanitizarParaCrash('fallo con 5819-1577'),
        'fallo con [telefono]');
    expect(CrashReport.sanitizarParaCrash('movil 6987 6543'),
        'movil [telefono]');
  });

  test('S-1: las formas ya cazadas no cambian', () {
    expect(CrashReport.sanitizarParaCrash('tel 58191577'),
        'tel [telefono]');
    expect(CrashReport.sanitizarParaCrash('tel +53 5819 1577'),
        'tel [telefono]');
    expect(CrashReport.sanitizarParaCrash('tel 5358191577'),
        'tel [telefono]');
    expect(CrashReport.sanitizarParaCrash('carnet 99123112345'),
        'carnet [carnet]');
    expect(CrashReport.sanitizarParaCrash('de a@b.cu hoy'),
        'de [correo] hoy');
  });

  test('S-1: texto sin PII queda intacto', () {
    expect(CrashReport.sanitizarParaCrash('pago de 2000 CUP el 2026-11-30'),
        'pago de 2000 CUP el 2026-11-30');
    expect(CrashReport.sanitizarParaCrash('sin numeros largos'),
        'sin numeros largos');
  });
}
