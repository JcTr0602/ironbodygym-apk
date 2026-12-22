// 1.50 · A6a-26 — _abrirWhatsAppRegalo: espejo + op del
// teléfono en una transacción con captura (sin espejo que
// afirme un teléfono nunca encolado) y launchUrl protegido.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<String> _guardarTelefonoRegalo');
  final f = src.substring(ini, src.indexOf('_compartirTarjetaRegalo', ini));

  test('updateMirrorTelefono y queueOp comparten transacción', () {
    expect(f, contains('dTel.transaction((txn)'));
    expect(f, contains('updateMirrorTelefono(widget.clienteId, tel8, txn: txn)'));
    expect('txn: txn'.allMatches(f).length, greaterThanOrEqualTo(2));
  });

  test('el fallo al guardar se anuncia y launchUrl va protegido', () {
    expect(f, contains("AppLog.error('ficha guardar teléfono regalo'"));
    expect(f, contains('No se pudo guardar el teléfono'));
    expect(f, contains("AppLog.error('ficha abrir WhatsApp regalo'"));
  });
}
