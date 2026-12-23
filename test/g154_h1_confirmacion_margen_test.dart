/// 1.54 (banco 1.53, H1): el desborde literal del ticket quedó
/// REFUTADO por medición; el defecto real era el relleno fijo
/// de 48 de las acciones de la pantalla de éxito, que las
/// dejaba más estrechas que el ticket (margen xxl=32). Cazador
/// geométrico a 360 dp: el borde izquierdo del TicketCobro y
/// el del botón de la acción extra comparten coordenada dx.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';

void main() {
  testWidgets('H1: ticket y acción extra alineados a la izquierda (360 dp)',
      (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'Cliente Uno',
        monto: '4000 CUP',
        nuevoVencimiento: '2027-01-22',
        accionExtra: AccionExtraConfirmacion(
          texto: 'Deshacer',
          icono: Icons.undo_rounded,
          alPulsar: () {},
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));

    final ticket = find.byType(TicketCobro);
    expect(ticket, findsOneWidget);
    final boton = find.widgetWithText(ElevatedButton, 'Deshacer');
    expect(boton, findsOneWidget);
    await t.ensureVisible(boton);
    await t.pump();

    final dxTicket = t.getTopLeft(ticket).dx;
    final dxBoton = t.getTopLeft(boton).dx;
    expect(dxBoton, dxTicket,
        reason: 'la acción extra nace en el mismo margen xxl '
            'que el ticket (32), no en el 48 fijo de antes');
    expect(dxTicket, 32.0);
    expect(t.takeException(), isNull);
  });
}
