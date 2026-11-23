/// 1.39 · Carril G-A «la cifra que se afirma» — regresión
/// de los helpers puros y del póster sin precio:
/// - G-A-17/18: neto por entrenador (listado + arrastre −
///   cubierto C1) y cubierto por moneda.
/// - G-A-25: la foto fresca de nómina difiere de la
///   confirmada si cambia el neto o cualquier componente.
/// - G-A-19: el sello del tipo personalizado sale de su
///   nombre; «50 %» solo con la mitad exacta del estándar.
/// - G-A-37: formato de la casa del precio y póster sin
///   caja de precio cuando no hay precio visible.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tipos_pago.dart';
import 'package:ironbody_gym/ui/detalle_suplemento.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:ironbody_gym/ui/pendiente.dart';
import 'package:ironbody_gym/ui/preview_cobro.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';

void main() {
  group('G-A-17/18 · netoPendienteEntrenador y cubiertoLibroC1', () {
    test('recogida aplicada: el neto baja, no se pide dos veces', () {
      // Debe 3 000, recogida de 2 000 ya aplicada entera.
      expect(
          netoPendienteEntrenador(
              listado: 3000, arrastre: 0, contribucion: 2000, exceso: 0),
          1000);
    });
    test('exceso sin aplicar no descuenta de más', () {
      // Recogidos 2 000 sin pagos que los cubran: exceso
      // 2 000, cubierto 0 — el neto sigue siendo el listado.
      expect(
          cubiertoLibroC1(contribucion: 2000, exceso: 2000), 0);
      expect(
          netoPendienteEntrenador(
              listado: 3000, arrastre: 0, contribucion: 2000, exceso: 2000),
          3000);
    });
    test('arrastre suma y el neto nunca es negativo', () {
      expect(
          netoPendienteEntrenador(
              listado: 1000, arrastre: 500, contribucion: 2000, exceso: 500),
          0);
    });
    test('USD: la misma fórmula con sus insumos', () {
      expect(
          netoPendienteEntrenador(
              listado: 50, arrastre: 0, contribucion: 50, exceso: 0),
          0);
    });
  });

  group('G-A-25 · fotoNominaDifiereDeConfirmada', () {
    bool difiere({
      double baseF = 12000,
      double bonoF = 0,
      double comisionF = 300,
      double adelantosF = 0,
      double deudaF = 0,
      double netoF = 12300,
      int pagaronF = 8,
    }) =>
        fotoNominaDifiereDeConfirmada(
          baseConfirmada: 12000,
          bonoConfirmado: 0,
          comisionConfirmada: 300,
          adelantosConfirmados: 0,
          deudaConfirmada: 0,
          netoConfirmado: 12300,
          pagaronConfirmados: 8,
          baseFresca: baseF,
          bonoFresco: bonoF,
          comisionFresca: comisionF,
          adelantosFrescos: adelantosF,
          deudaFresca: deudaF,
          netoFresco: netoF,
          pagaronFrescos: pagaronF,
        );

    test('foto idéntica: no difiere (liquidar directo)', () {
      expect(difiere(), isFalse);
    });
    test('neto distinto: difiere', () {
      expect(difiere(netoF: 12800, baseF: 12500), isTrue);
    });
    test('un componente cambia aunque el neto casualmente coincida', () {
      expect(difiere(bonoF: 500, adelantosF: 500), isTrue);
    });
    test('conteo de pagadores distinto: difiere', () {
      expect(difiere(pagaronF: 9, baseF: 13500, netoF: 13800), isTrue);
    });
    test('diferencia de medio centavo: no difiere', () {
      expect(difiere(netoF: 12300.005), isFalse);
    });
  });

  group('G-A-19 · sello del tipo personalizado', () {
    test('con nombre real, el sello es el nombre', () {
      expect(
          selloPrecioPreview('oferta', nombreTipo: 'Promo socios'),
          'PROMO SOCIOS');
      expect(
          escalonTextoPreview('oferta', nombreTipo: 'Promo socios'),
          'Promo socios');
    });
    test('sin nombre: 50 % solo con la mitad exacta del estándar', () {
      expect(
          selloPrecioPreview('oferta', monto: 1000, montoEstandar: 2000),
          'OFERTA 50 %');
      expect(
          escalonTextoPreview('oferta', monto: 1000, montoEstandar: 2000),
          'Oferta 50 %');
      expect(
          selloPrecioPreview('oferta', monto: 1200, montoEstandar: 2000),
          'OFERTA');
      expect(
          selloPrecioPreview('oferta', monto: 1500, montoEstandar: 2500),
          'OFERTA');
      expect(selloPrecioPreview('oferta'), 'OFERTA');
    });
    test('el nombre manda aunque el monto sea la mitad', () {
      expect(
          selloPrecioPreview('oferta',
              nombreTipo: 'Oferta socios', monto: 1000, montoEstandar: 2000),
          'OFERTA SOCIOS');
    });
    test('periodoSelDeCobro: el personalizado lleva nombre y estándar', () {
      final sel = periodoSelDeCobro(
        tipoSel: const TipoPago(
            id: 'tipo_7', nombre: 'Promo socios', monto: 1200, dias: 30),
        metodo: 'efectivo',
        meses: 1,
        diasTexto: '',
        montoTexto: '',
        esCasa: false,
        esMenor: false,
        preciosMapa: const {
          'mensual': 2000,
          'menores': 1500,
          'transfer': 2500,
          'semanal': 600,
          'quincenal': 1200,
        },
        filasEspecial: const [],
      );
      expect(sel.escalon, 'oferta');
      expect(sel.nombreTipo, 'Promo socios');
      expect(sel.montoEstandar, 2000);
      // Y el sello compuesto con esa selección no afirma 50 %.
      expect(
          selloPrecioPreview(sel.escalon,
              nombreTipo: sel.nombreTipo,
              monto: sel.monto,
              montoEstandar: sel.montoEstandar),
          'PROMO SOCIOS');
    });
    test('por transferencia el estándar es el de transferencia', () {
      final sel = periodoSelDeCobro(
        tipoSel: const TipoPago(
            id: 'tipo_8', nombre: 'Mitad transfer', monto: 1250, dias: 30),
        metodo: 'transferencia',
        meses: 1,
        diasTexto: '',
        montoTexto: '',
        esCasa: false,
        esMenor: false,
        preciosMapa: const {
          'mensual': 2000,
          'menores': 1500,
          'transfer': 2500,
          'semanal': 600,
          'quincenal': 1200,
        },
        filasEspecial: const [],
      );
      expect(sel.montoEstandar, 2500);
      expect(
          esMitadExactaDelEstandar(sel.monto, sel.montoEstandar), isTrue);
    });
  });

  group('G-A-37 · fmtPrecioCasa y póster', () {
    test('miles con punto, decimales con coma', () {
      expect(fmtPrecioCasa(1500.5), '1.500,50');
      expect(fmtPrecioCasa(50), '50,00');
      expect(fmtPrecioCasa(1234567.89), '1.234.567,89');
      expect(fmtPrecioCasa(0), '0,00');
    });

    testWidgets('póster sin precio visible: no pinta caja de precio',
        (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TarjetaWaProducto(
            nombre: 'Proteína X',
            presentacion: 'Bote 1 kg',
            precio: null,
          ),
        ),
      ));
      expect(find.text('Precio'), findsNothing);
      expect(find.textContaining('0,00'), findsNothing);
      expect(find.text('Proteína X'), findsOneWidget);
    });

    testWidgets('póster con precio: pinta su caja', (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TarjetaWaProducto(
            nombre: 'Proteína X',
            presentacion: 'Bote 1 kg',
            precio: 1500,
          ),
        ),
      ));
      expect(find.text('Precio'), findsOneWidget);
    });
  });
}
