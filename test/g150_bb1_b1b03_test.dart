// 1.50 B1b-03: una casa por cifra en el Panel del dueño.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/dashboard.dart').readAsStringSync();

  test('el héroe ya no pinta la utilidad ni la banda repite el mes', () {
    final ini = s.indexOf('Widget _tarjetaHeroe()');
    final heroe = s.substring(ini, s.indexOf('Widget _heroeCifra', ini));
    expect(heroe, isNot(contains('_heroeCifra(utilidad')));
    expect(heroe, isNot(contains('filaUtilidadBalance')));
    expect(heroe, contains("'Pendiente a entregar'"));
    final bandaIni = s.indexOf('Widget _bandaIngresos()');
    final banda = s.substring(bandaIni, s.indexOf('Widget _segmentoIngreso', bandaIni));
    expect(banda, isNot(contains("'Este mes'")));
    expect(banda, contains("'Hoy'"));
    expect(banda, contains("'7 días'"));
  });

  test('el desglose ya no repite ingresos brutos ni utilidad', () {
    final ini = s.indexOf('Widget _desgloses()');
    final d = s.substring(ini, s.indexOf('Widget _graficoDias', ini) > ini ? s.indexOf('Widget _graficoDias', ini) : ini + 6000);
    expect(d, isNot(contains("_filaDetalle('Ingresos brutos'")));
    expect(d, isNot(contains('_filaDetalle(utilidad.etiqueta')));
    expect(d, contains("_filaDetalle('Gastos'"));
    // La utilidad conserva su única casa: la banda de balance.
    expect(s, contains('Widget _bandaBalance()'));
  });
}
