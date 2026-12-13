// 1.50 A7f-09: timeout opcional por fuente en CargadorFuente.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/carga_honesta.dart';

void main() {
  test('sin timeout: la lectura lenta completa como siempre', () async {
    final c = CargadorFuente<int>();
    final ok = await c.cargar(() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return 7;
    });
    expect(ok, isTrue);
    expect(c.estado.fase, FaseCarga.datos);
    expect(c.estado.valor, 7);
  });
  test('con timeout: el vencimiento es error de la fuente, no cuelgue',
      () async {
    final c = CargadorFuente<int>();
    final ok = await c.cargar(
      () => Completer<int>().future, // nunca llega
      timeout: const Duration(milliseconds: 30),
    );
    expect(ok, isTrue);
    expect(c.estado.fase, FaseCarga.error);
    expect(c.estado.error, isA<TimeoutException>());
  });
}
