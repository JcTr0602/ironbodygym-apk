/// 1.41 · Cazadores de las correcciones del pase Neon
/// N141-02 (Ficha), adjudicadas en ADJ_N141-02:
/// -01 el ancla de vigencia no dice «Venció el» en un
///     congelado (su sello dice CONGELADO).
/// -02 el ancla del teléfono va en Flexible: con la
///     forma wa de 10 dígitos a escala 2,0 y 320 dp no
///     hay overflow ni la fecha queda a ancho 0.
/// -03 el ancla tocable nace en la línea compartida
///     (Align.topRight, no centrada en sus 48 dp).
/// -05 «Compras (histórico)» y el resumen del mes solo
///     nombran las monedas con importe (nada de
///     «0 CUP · 25 USD»).
/// -06 entre el mensaje de error de foto y «Reintentar»
///     hay separación, como tras el icono.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

Widget _cabecera({
  int? dias = 20,
  bool congelado = false,
  String? telefonoTexto,
  VoidCallback? onTelefonoTap,
  String? pagadoHastaTexto = '05/12/2026',
}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CabeceraFicha(
            nombre: 'Ana Pérez',
            foto: null,
            colorMarco: Colors.green,
            esCasa: false,
            dias: dias,
            congelado: congelado,
            heroTag: null,
            onFotoTap: null,
            onCambiarFoto: () {},
            pagadoHastaTexto: pagadoHastaTexto,
            telefonoTexto: telefonoTexto,
            onTelefonoTap: onTelefonoTap,
          ),
        ),
      ),
    );

void main() {
  group('N141-02-01 · el ancla no contradice al sello', () {
    testWidgets('congelado con el pagado_hasta ya pasado: '
        '«Pagado hasta», no «Venció el»', (t) async {
      await t.pumpWidget(_cabecera(congelado: true, dias: -12));
      expect(find.text('CONGELADO'), findsOneWidget);
      expect(find.text('Venció el'), findsNothing);
      expect(find.text('Pagado hasta'), findsOneWidget);
    });

    testWidgets('control: sin congelar, vencido dice '
        '«Venció el»', (t) async {
      await t.pumpWidget(_cabecera(dias: -12));
      expect(find.text('Venció el'), findsOneWidget);
      expect(find.text('Pagado hasta'), findsNothing);
    });
  });

  group('N141-02-02 · el ancla del teléfono acotada', () {
    testWidgets('forma wa de 10 dígitos a escala 2,0 y '
        '320 dp: sin overflow y la fecha conserva ancho',
        (t) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(
            textScaler: TextScaler.linear(2.0)),
        child: _cabecera(
          telefonoTexto: '5358191577',
          onTelefonoTap: () {},
        ),
      ));
      expect(t.takeException(), isNull,
          reason: 'sin Flexible el Row desbordaba');
      final fecha = t.getSize(find.text('05/12/2026'));
      expect(fecha.width, greaterThan(0),
          reason: 'la fecha de vigencia no puede quedar '
              'a ancho 0: es el dato del ancla izquierda');
    });
  });

  group('N141-02-03 · la línea de etiqueta compartida', () {
    testWidgets('con toque, «WhatsApp» nace a la misma '
        'altura que «Pagado hasta»', (t) async {
      await t.pumpWidget(_cabecera(
        telefonoTexto: '58191577',
        onTelefonoTap: () {},
      ));
      final yVigencia = t.getTopLeft(find.text('Pagado hasta')).dy;
      final yTelefono = t.getTopLeft(find.text('WhatsApp')).dy;
      expect(yTelefono, yVigencia,
          reason: 'centrada en sus 48 dp, el ancla caía '
              '4,0 dp bajo la línea compartida (medido en '
              'la adjudicación)');
    });
  });

  group('N141-02-05 · importes en cero no se pintan', () {
    test('histórico solo en USD: sin «0 CUP»', () {
      expect(textoComprasHistoricoFicha(cup: 0, usd: 25),
          'Compras (histórico): 25 USD');
    });

    test('histórico en ambas monedas: las dos, como '
        'siempre', () {
      expect(textoComprasHistoricoFicha(cup: 1500, usd: 25),
          'Compras (histórico): 1.500 CUP · 25 USD');
    });

    test('histórico solo en CUP y en cero', () {
      expect(textoComprasHistoricoFicha(cup: 1500, usd: 0),
          'Compras (histórico): 1.500 CUP');
      expect(textoComprasHistoricoFicha(cup: 0, usd: 0), '');
    });

    test('hermana: el resumen del mes solo-USD tampoco '
        'pinta el «0 CUP»', () {
      expect(
          textoResumenMesFicha(
              nPagos: 0,
              sumaPagos: 0,
              nVentas: 2,
              sumaVentasCup: 0,
              sumaVentasUsd: 40,
              nMovimientos: 2),
          '2 ventas · 40 USD');
      // Y con ambas monedas, la composición no cambia.
      expect(
          textoResumenMesFicha(
              nPagos: 0,
              sumaPagos: 0,
              nVentas: 2,
              sumaVentasCup: 1200,
              sumaVentasUsd: 40,
              nMovimientos: 2),
          '2 ventas · 1.200 CUP · 40 USD');
    });
  });

  group('N141-02-06 · el aviso de foto respira', () {
    testWidgets('entre el mensaje de error y «Reintentar» '
        'hay separación también al elidir', (t) async {
      t.view.physicalSize = const Size(320, 800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(1.8)),
        child: MaterialApp(
          home: Scaffold(
            body: AvisoFotoFicha(estado: 'error', onReintentar: _noop),
          ),
        ),
      ));
      final mensaje = t.getRect(find.text('La foto no se pudo subir'));
      final reintentar = t.getRect(find.text('Reintentar'));
      expect(reintentar.left - mensaje.right, greaterThan(0),
          reason: 'sin el SizedBox el hueco medido era 0,0: '
              'el mensaje elidido quedaba pegado a '
              '«Reintentar»');
    });
  });
}

void _noop() {}
