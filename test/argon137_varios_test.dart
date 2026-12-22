/// 1.38 · ARGON-137 (varios) — B3, B5 y B7.
///
/// B3 (BAJA): con el libro fallido, «Bonos: 0 CUP» se
/// pintaba e imprimía como un cero real; adelantos y
/// deuda ya salían «—». El recibo es función pura: se
/// prueba directo.
///
/// B5 (BAJA): el héroe de PorCobrarScreen conservaba la
/// cifra anterior de fiados tras un fallo de recarga
/// mientras el subtítulo decía «no se pudo cargar»: al
/// fallar, los fiados vuelven a «sin dato». (La costura
/// vive en los callbacks de la pestaña incrustada; se
/// cubre por revisión del área, sin test de pantalla
/// propio por el peso del arnés de las dos pestañas.)
///
/// B7 (BAJA): el botón «Renovar» de la ficha vivía en un
/// SizedBox de ancho FIJO 136: con la letra grande del
/// sistema, icono + texto no cabían. Se prueba el patrón:
/// el ancho fijo desborda a escala 2.0 en 360 dp y el
/// mínimo (ConstrainedBox minWidth 136) no.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

String _recibo({bool libroFallo = false, double bonos = 0}) =>
    textoReciboNomina(
      pref: '2026-11',
      clientesPagados: 10,
      tarifa: 150,
      dosis: 2,
      comision: 100,
      bonos: bonos,
      adelantosMes: 0,
      deudaEntrante: 0,
      sello: 'SELLO',
      syncTexto: 'SYNC',
      libroFallo: libroFallo,
    );

void main() {
  test('B3 · con libroFallo el recibo imprime «Bonos: —», '
      'no un cero fingido', () {
    final r = _recibo(libroFallo: true);
    expect(r, contains('Bonos: —'));
    expect(r, isNot(contains('Bonos: 0 CUP')));
    expect(r, contains('NETO PARCIAL'));
  });

  test('B3 · sin fallo, los bonos se imprimen con su signo '
      '(contrato B-04 intacto)', () {
    expect(_recibo(bonos: 500), contains('Bonos: +500 CUP'));
    expect(_recibo(bonos: -500), contains('Bonos: -500 CUP'));
    // 1.53 (20×20): en cero la línea NO se imprime —
    // regla de la casa «filas en cero no aparecen»; el
    // signo se sigue imprimiendo cuando hay bono.
    expect(_recibo(bonos: 0), isNot(contains('Bonos:')));
  });

  testWidgets(
      'B7 · «Renovar» con letra grande: el ancho fijo 136 '
      'desborda; el mínimo de 136 no', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // El patrón se prueba AISLADO (solo el botón, en una
    // Row como la de la ficha): lo que B7 cambia es el
    // ancho DEL BOTÓN, no su reparto con «Cobrar». La
    // variante nueva replica la ficha exacta:
    // IntrinsicWidth + mínimo 136 (sin IntrinsicWidth,
    // BotonSecundario — que pide ancho infinito — revienta
    // en una Row; lo cazó la corrida del 2026-11-21).
    Widget fila({required bool fijo}) => MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    if (fijo)
                      SizedBox(
                        width: 136,
                        child: BotonSecundario(
                            texto: 'Renovar',
                            icono: Icons.refresh_rounded,
                            onPressed: () {}),
                      )
                    else
                      IntrinsicWidth(
                        child: ConstrainedBox(
                          constraints:
                              const BoxConstraints(minWidth: 136),
                          child: BotonSecundario(
                              texto: 'Renovar',
                              icono: Icons.refresh_rounded,
                              onPressed: () {}),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );

    // El patrón VIEJO (ancho fijo) APRIETA el botón a 136
    // aunque el contenido pida más: el texto se recorta.
    // (BotonSecundario recorta sin lanzar excepción de
    // desborde — verificado en la corrida del 2026-11-21 —,
    // así que el contraste se mide en ANCHO, no en
    // excepciones.)
    await tester.pumpWidget(fila(fijo: true));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(BotonSecundario)).width,
        136,
        reason: 'B7: con 136 fijos el botón no puede crecer '
            'y «Renovar» se recorta a escala 2.0');

    // El patrón NUEVO (136 como mínimo) crece lo que el
    // texto necesita y no falla.
    await tester.pumpWidget(fila(fijo: false));
    expect(tester.takeException(), isNull,
        reason: 'con minWidth el botón toma el ancho que '
            'el texto necesita');
    expect(
        tester.getSize(find.byType(BotonSecundario)).width,
        greaterThan(136),
        reason: 'con minWidth el botón crece más allá de 136');
    expect(find.text('Renovar'), findsOneWidget);
  });
}
