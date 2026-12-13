// 1.50 B2a-14: barra compacta plana (elevación 0), Casa
// con su token casaMarco y radio unificado, cumpleaños
// en verde de celebración (no oro de logro).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('barra compacta sin sombra', () {
    final i = s.indexOf('Widget _barraCompactaFicha');
    final tramo = s.substring(i, i + 3200);
    expect(tramo, contains('elevation: 0,'));
    expect(tramo, isNot(contains('elevation: 2,')));
  });

  test('Casa con casaMarco y radio lg', () {
    expect(s, contains('Border.all(color: AppColores.casaMarco)'));
    final i = s.indexOf('Cuenta a la Casa — no cobra mensualidad');
    final tramo = s.substring(i - 1600, i);
    expect(tramo, contains('BorderRadius.circular(AppRadio.lg)'));
  });

  test('cumpleaños en éxito, no en naranja ni dorado', () {
    final i = s.indexOf('¡Cumpleaños hoy!');
    final tramo = s.substring(i - 1600, i + 400);
    expect(tramo, contains('color: AppColores.exito'));
    expect(tramo, contains('.exitoTexto(context)'));
  });
}
