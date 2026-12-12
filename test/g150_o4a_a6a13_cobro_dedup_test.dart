// 1.50 · A6a-13 — _pagarFlujo/_renovarFlujo comparten preámbulo
// (_prepararCobroFicha) y cierre (_aplicarCobroFicha); el cierre
// NO recarga ni empuja si el preview se canceló.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();

  test('existe el preámbulo y el cierre únicos de cobro', () {
    expect(src, contains('_prepararCobroFicha()'));
    expect(src, contains('_aplicarCobroFicha('));
  });

  test('ambos flujos usan el preámbulo y el cierre comunes', () {
    final pagar = src.substring(src.indexOf('Future<void> _pagarFlujo'));
    final pagarFin = pagar.substring(0, pagar.indexOf('\n  }\n'));
    expect(pagarFin, contains('_prepararCobroFicha()'));
    expect(pagarFin, contains('_aplicarCobroFicha('));
    expect(pagarFin, isNot(contains('cobrarConPreviewYRecibo')));
    final renovar = src.substring(src.indexOf('Future<void> _renovarFlujo'));
    final renovarFin = renovar.substring(0, renovar.indexOf('\n  }\n'));
    expect(renovarFin, contains('_prepararCobroFicha()'));
    expect(renovarFin, contains('_aplicarCobroFicha('));
    expect(renovarFin, isNot(contains('cobrarConPreviewYRecibo')));
  });

  test('el cierre no recarga ni empuja al cancelar', () {
    final cierre = src.substring(src.indexOf('_aplicarCobroFicha('));
    final cuerpo = cierre.substring(0, cierre.indexOf('\n  }\n'));
    final iCancel = cuerpo.indexOf('ResultadoCobro.cancelado');
    final iCargar = cuerpo.indexOf('_cargar();');
    expect(iCancel, greaterThanOrEqualTo(0));
    expect(iCargar, greaterThan(iCancel));
  });
}
