// 1.50 (B10c-04, MATIZADA) — la X de descarte del
// aviso de turnos sin reporte: su área ya era 48×48
// (padding lg + icono, con Semantics y tooltip); el
// signo crece de 16 a 20 para leerse como el descarte
// que es dentro de su blanco.
// Test de fuente (patrón BB-1, métodos privados de
// Home).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/home.dart').readAsStringSync();
  final ini = s.indexOf('Widget _avisoTurnosSinReporte()');
  final aviso = s.substring(ini, ini + 6500);

  test('B10c-04: el signo de descarte es 20 y su área sigue en 48', () {
    expect(aviso, contains('Icons.close_rounded'));
    final iIcono = aviso.indexOf('Icons.close_rounded');
    final trozo = aviso.substring(iIcono, iIcono + 120);
    expect(trozo, contains('size: 20'));
    expect(aviso, contains('EdgeInsets.all(AppEspacio.lg)'));
    expect(aviso, contains("label: 'Descartar aviso de turnos sin reporte'"));
  });
}
