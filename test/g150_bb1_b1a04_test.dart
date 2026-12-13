// 1.50 B1a-04: contadores unificados; reportes Plus en «Te espera».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart'
    show gruposTitularTeEspera, urgenciasHome;

void main() {
  test('reportes Plus suman en porDecidir y en la insignia', () {
    final g = gruposTitularTeEspera(
        bandejaAccion: 1,
        buzon: 1,
        planes: 0,
        vencenHoy: 0,
        atrasados: 0,
        reportesPlus: 3);
    expect(g.porDecidir, 5);
    // La otra voz (cáscara) ya contaba los reportes vía
    // SenalAtencion.total: ambas incluyen la misma fuente.
    expect(urgenciasHome(atras: 0, incidencias: 0, atencion: 3), 3);
  });

  test('el llamador pasa la señal verificada de atención', () {
    final s = File('lib/ui/home.dart').readAsStringSync();
    expect(s,
        contains('reportesPlus: _atencion.sinVerificar ? 0 : _atencion.reportesPlus'));
    expect(s, isNot(contains('int conteoTitularEspera')));
  });
}
