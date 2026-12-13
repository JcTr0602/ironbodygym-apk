// 1.50 B1a-03: planes y cumpleaños fuera de la tira, en filas finas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();

  test('la tira ya no calcula planes ni cumpleaños', () {
    final ini = s.indexOf('List<({IconData icono, String texto, int conteo, Color color, VoidCallback ir})>\n      _calcularFilasAtencion()');
    final calc = s.substring(ini, s.indexOf('_filasFinasAtencion() {', ini));
    expect(calc, isNot(contains('Planes nutricionales pedidos')));
    expect(calc, isNot(contains("texto: 'Cumpleaños'")));
  });

  test('las filas finas conservan destinos y condiciones', () {
    final ini = s.indexOf('_filasFinasAtencion() {');
    final finas = s.substring(ini, s.indexOf('Widget _filaFinaAtencion(', ini));
    expect(finas, contains('hayPlanesPendientes(_planesPendientes)'));
    expect(finas, contains('PlanesPendientesScreen()'));
    expect(finas, contains('CumpleanosScreen()'));
    expect(s, contains('Widget _filaFinaAtencion('));
  });
}
