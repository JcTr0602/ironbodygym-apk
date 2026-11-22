/// CAMPO-G18 (reporte de campo de Jc, 2026-11-21): en el
/// recibo tras un cobro había TRES botones de envío que se
/// pisaban — «Enviar recibo por WhatsApp» (texto), «Enviar
/// comprobante» (la foto del ticket) y «Enviar tarjeta» (el
/// póster) — y los de imagen salían por el selector genérico,
/// sin número. Contrato nuevo:
///
/// - La botonera del recibo de cobro es: envío de texto por
///   WhatsApp como acción principal ÚNICA + la tarjeta como
///   ÚNICA imagen + «Entendido». La foto del ticket no existe.
/// - El envío de texto nace dirigido al número del cliente:
///   la URL es wa.me/<número normalizado con el 53> con el
///   texto del recibo precargado (urlWaReciboCobro).
/// - Sin teléfono no hay wa.me posible: el modo cae a
///   «agregar_telefono» (con cliente) o a ninguna acción
///   (sin cliente), sin romper el flujo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart' show normalizarTelefonoWaMe;
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';
import 'package:ironbody_gym/ui/preview_cobro.dart'
    show modoAccionExtraReciboCobro, urlWaReciboCobro;

void main() {
  group('CAMPO-G18 · el envío de texto nace dirigido al cliente', () {
    test('la URL lleva el número normalizado y el texto precargado', () {
      // El número del cliente tal y como sale de su ficha:
      // 8 dígitos → normalizarTelefonoWaMe antepone el 53.
      final wa = normalizarTelefonoWaMe('58123456');
      expect(wa, '5358123456');
      final url = urlWaReciboCobro(wa, 'Recibo de pago: 2.000 CUP');
      expect(url,
          'https://wa.me/5358123456?text=Recibo%20de%20pago%3A%202.000%20CUP');
    });

    test('un número que ya trae el 53 queda tal cual en la URL', () {
      final wa = normalizarTelefonoWaMe('+53 58123456');
      expect(wa, '5358123456');
      expect(urlWaReciboCobro(wa, 'Hola'),
          'https://wa.me/5358123456?text=Hola');
    });

    test('sin teléfono válido no hay modo whatsapp: repliegue', () {
      // Sin número pero con cliente: se ofrece agregarlo en
      // el acto (y el envío posterior usa ese número).
      expect(
          modoAccionExtraReciboCobro(telefonoWa: null, clienteId: 5),
          'agregar_telefono');
      expect(
          modoAccionExtraReciboCobro(telefonoWa: '', clienteId: 5),
          'agregar_telefono');
      // Sin cliente identificado: ninguna acción de envío y
      // el recibo sigue cerrando con «Entendido».
      expect(
          modoAccionExtraReciboCobro(telefonoWa: null, clienteId: null),
          'ninguna');
      // Con teléfono: el modo es el envío dirigido de siempre.
      expect(
          modoAccionExtraReciboCobro(
              telefonoWa: '5358123456', clienteId: 5),
          'whatsapp');
    });
  });

  testWidgets(
      'CAMPO-G18 · botonera del recibo de cobro: texto '
      'dirigido + tarjeta como única imagen, sin comprobante',
      (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    var pulsado = false;
    await t.pumpWidget(MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'María Pérez',
        monto: '2000 CUP',
        nuevoVencimiento: '2026-12-03',
        accionExtra: AccionExtraConfirmacion(
          texto: 'Enviar recibo por WhatsApp',
          icono: Icons.send_rounded,
          alPulsar: () => pulsado = true,
        ),
        comprobantePie: 'Recibo de pago de prueba',
        tarjetaWa: const SizedBox(width: 10, height: 10),
        tarjetaTexto: 'Recibo de pago de prueba',
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));

    // Una sola acción principal de envío y una sola imagen.
    expect(find.text('Enviar recibo por WhatsApp'), findsOneWidget);
    expect(find.text('Enviar tarjeta'), findsOneWidget);
    expect(find.text('Enviar comprobante'), findsNothing,
        reason: 'la foto del ticket era la misma imagen del '
            'recibo que la tarjeta, por el mismo selector');
    expect(find.byIcon(Icons.image_rounded), findsOneWidget,
        reason: 'solo queda el botón de imagen de la tarjeta');
    expect(find.text('Entendido'), findsOneWidget);

    // La acción principal es la del texto dirigido.
    await t.tap(find.text('Enviar recibo por WhatsApp'));
    expect(pulsado, isTrue);
  });

  testWidgets(
      'CAMPO-G18 · sin teléfono ni tarjeta el recibo no se '
      'rompe: solo queda «Entendido»', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(const MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'María Pérez',
        monto: '2000 CUP',
        nuevoVencimiento: '2026-12-03',
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Enviar recibo por WhatsApp'), findsNothing);
    expect(find.text('Enviar tarjeta'), findsNothing);
    expect(find.text('Enviar comprobante'), findsNothing);
    expect(find.text('Entendido'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
