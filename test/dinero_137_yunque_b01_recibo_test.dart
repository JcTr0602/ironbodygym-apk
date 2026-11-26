/// Yunque 1.37 · Corrección B-01 (MEDIA, fila 137-11 parcial):
/// el recibo exportable de Mi Nómina hereda la marca de
/// parcial cuando el libro de adelantos falló.
///
/// En pantalla la tarjeta ya marcaba el neto «parcial»
/// (adelantos/deuda en «—» y aviso «este neto NO los
/// descuenta»), pero `textoReciboNomina` imprimía
/// «Adelantos −0 · Deuda −0 · NETO ESTIMADO» sin advertencia:
/// el texto que el entrenador copia y reenvía salía como
/// neto bueno. Aquí se fija el contrato del recibo parcial:
/// sin ceros fingidos, neto rotulado PARCIAL y el aviso en
/// lenguaje sencillo.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

void main() {
  String recibo({
    double bonos = 0,
    double adelantos = 0,
    double deuda = 0,
    bool libroFallo = false,
  }) =>
      textoReciboNomina(
        pref: '2026-10',
        clientesPagados: 90,
        tarifa: 150,
        dosis: 10,
        comision: 500,
        bonos: bonos,
        adelantosMes: adelantos,
        deudaEntrante: deuda,
        sello: 'VISTA PREVIA',
        syncTexto: 'Sync: hoy 08:00',
        libroFallo: libroFallo,
      );

  test('B-01: con libro fallido el recibo es PARCIAL, sin ceros fingidos',
      () {
    // El llamador real pasa adelantos/deuda en 0 cuando el
    // libro falló (los getters caen a 0 con el libro null):
    // el recibo NO puede presentar esos ceros como datos.
    final r = recibo(libroFallo: true);
    expect(r, isNot(contains('Adelantos del mes: -0')),
        reason: 'el 0 de adelantos es fingido: no se leyó el libro');
    expect(r, isNot(contains('Deuda arrastrada: -0')),
        reason: 'el 0 de deuda es fingido: no se leyó el libro');
    expect(r, contains('Adelantos del mes: —'));
    expect(r, contains('Deuda arrastrada: —'));
    expect(r, isNot(contains('NETO ESTIMADO')),
        reason: 'un neto parcial no se rotula como el estimado bueno');
    expect(r, contains('NETO PARCIAL: 14.000 CUP'),
        reason: 'base 13500 + comisión 500, sin descontar lo no leído');
    expect(r, contains('NO descuenta'),
        reason: 'el aviso va en lenguaje sencillo, como en la tarjeta');
    expect(r, contains('no se pudieron leer'));
  });

  test('B-01: parcial no descuenta aunque lleguen cifras en los parámetros',
      () {
    // Si el libro no se leyó, sus cifras no existen: el neto
    // parcial no resta adelantos/deuda «por si acaso».
    final r = recibo(libroFallo: true, adelantos: 3000, deuda: 1000);
    expect(r, contains('NETO PARCIAL: 14.000 CUP'));
    expect(r, isNot(contains('-3000')));
    expect(r, isNot(contains('-1000')));
  });

  test('B-01: sin fallo, el recibo sigue como siempre (estimado)', () {
    final r = recibo(adelantos: 3000, deuda: 1000);
    expect(r, contains('Adelantos del mes: -3.000 CUP'));
    expect(r, contains('Deuda arrastrada: -1.000 CUP'));
    // E1-G3: separador de miles con punto (fmtMonto).
    expect(r, contains('NETO ESTIMADO: 10.000 CUP'));
    expect(r, isNot(contains('NETO PARCIAL')));
    expect(r, isNot(contains('NO descuenta')));
  });
}
