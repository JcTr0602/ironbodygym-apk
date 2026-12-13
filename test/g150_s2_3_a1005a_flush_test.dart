// 1.50 S2-3 (A10-05·a): _flush agrupa el lote por firma
// (absorción BT-02 dentro del lote) y la poda por conteo
// se mantiene como seguridad.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/app_log.dart';

void main() {
  test('agruparLotePorFirma funde misma firma en ventana', () {
    final base = DateTime(2026, 12, 13, 8, 0);
    Map<String, dynamic> it(String firma, int reps, int min) => {
          'firma': firma,
          'repeticiones': reps,
          'ts': base.add(Duration(minutes: min)).toIso8601String(),
          'detalle': 'd-$firma',
        };
    final out = AppLog.agruparLotePorFirma([
      it('a', 1, 0),
      it('a', 2, 5),
      it('b', 1, 1),
      it('a', 1, 30), // fuera de ventana de 10 min: no se funde
      {'ts': base.toIso8601String(), 'detalle': 'sin firma'},
    ]);
    expect(out.length, 4);
    expect(out[0]['repeticiones'], 3);
    expect(out[0]['ts'], it('a', 0, 5)['ts']);
    expect(out[2]['repeticiones'], 1);
  });

  test('A10-05·a · poda por conteo sigue presente', () {
    final src = File('lib/app_log.dart').readAsStringSync();
    expect(src.contains('LIMIT 1000'), isTrue);
    expect(src.contains('LIMIT 4000'), isTrue);
    expect(src.contains('_agruparLotePorFirma('), isTrue);
  });
}
