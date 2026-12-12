// 1.50 · A6a-22 (ADJ-150-10 acotada) — los flujos restantes de
// la ficha escriben op en cola + reflejo en espejo dentro de
// UNA transacción SQLite (el cobro ya lo hizo P-GES-86; el
// regalo de WhatsApp es A6a-26 y la foto A6a-27).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  String flujo(String desde, String hasta) {
    final i = src.indexOf(desde);
    return src.substring(i, src.indexOf(hasta, i));
  }

  test('cuenta casa: op y espejo en la misma transacción', () {
    final f = flujo('_cambiarCuentaCasaFlujo', '_cambiarProtegido');
    expect(f, contains('transaction((txn)'));
    expect(f, contains("tipo: 'cuenta_casa'"));
    expect(f, contains('updateMirrorCuentaCasa'));
    expect('txn: txn'.allMatches(f).length, greaterThanOrEqualTo(2));
  });

  test('protegido: op y espejo en la misma transacción', () {
    final f = flujo('_cambiarProtegidoFlujo', '_pagar()');
    expect(f, contains('transaction((txn)'));
    expect(f, contains('updateMirrorProtegido'));
    expect('txn: txn'.allMatches(f).length, greaterThanOrEqualTo(2));
  });

  test('editar / sensible / notas: op y espejo en una transacción', () {
    for (final nombre in ['_editarFlujo', '_editarSensibleFlujo', '_editarNotasFlujo']) {
      final i = src.indexOf('Future<void> $nombre');
      final f = src.substring(i, i + 16000);
      expect(f, contains('transaction((txn)'), reason: nombre);
    }
  });

  test('papelera y congelar legado: op y espejo en una transacción', () {
    final pap = flujo('_aPapeleraFlujo', '_congelar()');
    expect(pap, contains('transaction((txn)'));
    final cong = flujo('_congelarFlujo', '_corregirPago');
    expect(cong, contains('transaction((txn)'));
  });
}
