// 1.50 · A6c-10 — Cumpleaños abre cargando solo «Próximos
// 7 días»: la pestaña del mes (cumpleanosDelMesAnio + sus
// consultas de regalos) se difiere a la primera visita.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/cumpleanos.dart').readAsStringSync();

  test('la carga principal solo pide el mes si ya se visitó la pestaña',
      () {
    expect(src, contains('bool _mesPedido = false;'));
    expect(src, contains('final mes = _mesPedido'));
    expect(src, contains(': <Map<String, dynamic>>[];'));
  });

  test('la primera visita a la pestaña dispara _cargarMes', () {
    expect(src, contains('Future<void> _cargarMes() async'));
    expect(src, contains('unawaited(_cargarMes());'));
    expect(src, contains("_mesClaveCargada != '\$_mesSel-\$_anioSel'"));
  });

  test('el fallo de regalos suma las dos mitades por separado', () {
    expect(src, contains('_falloRegalosProx = regalados == null;'));
    expect(src,
        contains('_falloRegalos = _falloRegalosProx || _falloRegalosMes;'));
  });
}
