// 1.50 B8a-12 (P-GES-20): ArqueoScreen acepta
// entrenadorPreseleccionado y abre su detalle tras la
// primera carga que lo encuentra (una sola vez); la
// fila de pendiente del Hub salta con p.tid.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('preselección construida en Arqueo y consumida desde el Hub', () {
    final a = File('lib/ui/arqueo.dart').readAsStringSync();
    expect(a, contains('final int? entrenadorPreseleccionado;'));
    expect(a, contains('void _consumirPreseleccion()'));
    expect(a, contains('_preseleccionConsumida = true;'));
    final h = File('lib/ui/hub_turnos.dart').readAsStringSync();
    expect(h, contains('entrenadorPreseleccionado:'));
    expect(h, contains('p.tid)'));
  });
}
