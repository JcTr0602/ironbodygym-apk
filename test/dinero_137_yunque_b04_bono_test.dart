/// Yunque 1.37 · Corrección B-04 (BAJA, de paso con B-01,
/// misma función): el recibo de nómina imprimía el bono con
/// un '+' fijo — un bono negativo (descuento) salía como
/// «Bonos: +-500 CUP», con el signo contradictorio. La
/// pantalla ya lo resolvía con `fmtBonoConSigno` desde
/// 136-799; el recibo usa la misma función.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

void main() {
  String recibo(double bonos) => textoReciboNomina(
        pref: '2026-10',
        clientesPagados: 90,
        tarifa: 150,
        dosis: 10,
        comision: 500,
        bonos: bonos,
        adelantosMes: 0,
        deudaEntrante: 0,
        sello: 'VISTA PREVIA',
        syncTexto: 'Sync: hoy 08:00',
      );

  test('B-04: bono negativo (descuento) sin el «+» contradictorio', () {
    final r = recibo(-500);
    expect(r, contains('Bonos: -500 CUP'));
    expect(r, isNot(contains('+-500')));
    expect(r, isNot(contains('+−500')));
  });

  test('B-04: bono positivo conserva su «+»', () {
    expect(recibo(500), contains('Bonos: +500 CUP'));
  });

  test('B-04: sin bono, la línea no aparece (y no inventa signo)', () {
    // 1.53 (20×20): en cero la línea de bonos no se
    // imprime — regla de la casa «filas en cero no
    // aparecen»; con bono, el signo se conserva (B-04).
    expect(recibo(0), isNot(contains('Bonos:')));
  });
}
