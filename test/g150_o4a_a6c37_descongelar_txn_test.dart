// 1.50 · A6c-37 (ADJ-150-10) — Tras el cierre remoto,
// op cambiar_estado + espejo van en UNA transacción local;
// si falla, el aviso aclara que la pausa ya cerró en el
// servidor.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/congelados.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _descongelarInterno');
  final f = src.substring(ini);

  test('op y espejo comparten transacción', () {
    expect(f, contains('await d.transaction((txn) async {'));
    expect(f, contains('txn: txn,'));
    expect(f, contains(".updateMirrorEstado(id, 'activo', txn: txn);"));
  });

  test('el error distingue el cierre remoto ya hecho', () {
    expect(f, contains('ya se cerró en '));
  });
}
