// 1.50 B3-19: la tarifa del pago diario se carga en
// _cargarTarifaDiario() (extraída del initState, con
// reintento en la cabecera) y la cabecera no enseña
// «0 CUP por turno» mientras no hay tarifa.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('carga de tarifa extraída, reintentable y sin 0 CUP', () {
    final s = File('lib/ui/pago_diario.dart').readAsStringSync();
    expect(s, contains('Future<void> _cargarTarifaDiario() async'));
    expect(s, contains('onPressed: _cargarTarifaDiario'));
    expect(s, contains("'Pago diario · cargando tarifa…'"));
    expect(s, contains("'Pago diario · sin tarifa cargada'"));
    // El initState delega, no carga en línea.
    final iInit = s.indexOf('void initState()');
    final tramoInit = s.substring(iInit, s.indexOf('_cargarHoy();', iInit));
    expect(tramoInit, contains('_cargarTarifaDiario();'));
    expect(tramoInit, isNot(contains('getAjustes()')));
  });
}
