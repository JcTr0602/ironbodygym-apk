// 1.50 A5b-17: cuenta atrás de Deshacer desde retener_hasta.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

void main() {
  test('segundos restantes derivados del retener_hasta real', () {
    final ahora = DateTime(2026, 12, 13, 10, 0, 0);
    expect(
        segundosRestantesDeshacer(
            ahora.add(const Duration(seconds: 9)), ahora),
        9);
    expect(
        segundosRestantesDeshacer(
            ahora.add(const Duration(milliseconds: 1500)), ahora),
        2);
    expect(segundosRestantesDeshacer(ahora, ahora), 0);
    expect(
        segundosRestantesDeshacer(
            ahora.subtract(const Duration(seconds: 3)), ahora),
        0);
    expect(segundosRestantesDeshacer(null, ahora), 15);
  });
  test('clave de zona: misma prioridad que el hijo (vencida > subio)', () {
    String k(
            {bool m = false,
            bool d = false,
            bool p = false,
            bool v = false,
            bool s = false,
            bool c = false,
            bool y = false}) =>
        claveZonaDeshacer(
            montoDifiere: m,
            deshecho: d,
            puedeDeshacer: p,
            vencida: v,
            sinComprobar: s,
            comprobando: c,
            yaSubio: y);
    expect(k(v: true, y: true), 'vencida');
    expect(k(p: true, v: true), 'deshacer');
    expect(k(y: true), 'subio');
    expect(k(), 'nada');
    expect(k(m: true, p: true), 'montodifiere');
  });
}
