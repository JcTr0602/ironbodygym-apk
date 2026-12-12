// 1.50 · A6b-29 — _retirar (foto personal) captura cliente,
// generación y path ANTES del diálogo y de la RPC, como
// _consultar: la reutilización en vuelo no cruza clientes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/foto_personal_ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _retirar()');
  final f = src.substring(ini, src.indexOf('/// 1.25 T58', ini));

  test('captura id/generación/path antes del diálogo', () {
    final iCap = f.indexOf('final idRetiro = widget.clienteId;');
    final iDlg = f.indexOf('await showDialog<bool>');
    expect(iCap, greaterThanOrEqualTo(0));
    expect(iDlg, greaterThan(iCap));
    expect(f, contains('final genRetiro = ++_consultaGen;'));
    expect(f, contains('final pathRetiro = _path;'));
  });

  test('la RPC y la invalidación usan lo capturado', () {
    expect(f, contains("'p_cliente_id': idRetiro"));
    expect(f, contains('FotoCache.instance.invalidar(pathRetiro)'));
    expect(f, contains('if (!vigenteRetiro()) return;'));
  });
}
