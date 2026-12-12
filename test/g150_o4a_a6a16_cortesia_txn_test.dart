// 1.50 · A6a-16 — la cortesía aplica espejo+op+procedencia en
// UNA transacción (como el cumpleaños, P-GES-86), releyendo
// pagado_hasta dentro de ella; el snack afirma la fecha final
// de la transacción, no la foto previa al diálogo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _regalarMesCortesiaFlujo');
  final flujo = src.substring(ini, src.indexOf('_reenviarWhatsApp', ini));

  test('la cortesía envuelve sus tres escrituras en una transacción', () {
    expect(flujo, contains('d.transaction((txn)'));
    expect(flujo, contains('updateMirrorPagadoHasta'));
    expect(flujo, contains("tipo: 'regalar_mes'"));
    expect(flujo, contains('registrarProcedenciaPago'));
    // Las tres escrituras viajan con txn:
    expect('txn: txn'.allMatches(flujo).length,
        greaterThanOrEqualTo(3));
  });

  test('relee pagado_hasta dentro de la transacción', () {
    final iTxn = flujo.indexOf('d.transaction((txn)');
    final iRelee = flujo.indexOf("txn.query('clientes'", iTxn);
    expect(iRelee, greaterThan(iTxn));
    expect(flujo, contains('nuevoHastaFinal'));
  });

  test('el snack afirma la fecha de la transacción y hay error visible',
      () {
    expect(flujo, contains('fmtFecha(nuevoHastaFinal)'));
    expect(flujo, contains('No se pudo dar el mes de cortesía'));
  });
}
