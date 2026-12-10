// F3B-05 (1.48): el ticket único del cobro — la revisión
// y el éxito comparten esqueleto (TicketCobro): importe
// héroe arriba, solo filas existentes y, por
// transferencia, la tarjeta de datos dentro del ticket
// con el móvil de confirmación grande y Copiar/Enviar
// nombrados.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';
import 'package:ironbody_gym/ui/preview_cobro.dart';

Widget _preview({required String metodo, Map<String, String>? datos}) {
  return MaterialApp(
    home: PreviewCobroScreen(
      nombreCliente: 'Ana Díaz',
      montoTexto: '2.500 CUP',
      montoValor: 2500,
      metodoTexto: metodo,
      periodoTexto: 'Mensual',
      nuevoVencimientoTexto: '5 de enero de 2027',
      fechaTexto: '10 de diciembre de 2026',
      datosTransferencia: datos,
      telefonoClienteWa: '5351111111',
    ),
  );
}

void main() {
  testWidgets('TicketCobro: héroe arriba y filas en orden',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TicketCobro(
            heroe: Text('HEROE'),
            filas: [Text('FILA1'), Text('FILA2')],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
        tester.getTopLeft(find.text('HEROE')).dy,
        lessThan(tester.getTopLeft(find.text('FILA1')).dy));
    expect(
        tester.getTopLeft(find.text('FILA1')).dy,
        lessThan(tester.getTopLeft(find.text('FILA2')).dy));
  });

  testWidgets(
      'preview por transferencia: la tarjeta de datos vive '
      'en el ticket, con el móvil grande', (tester) async {
    await tester.pumpWidget(_preview(
      metodo: 'Transferencia',
      datos: const {
        'bandec': '9224129972035419',
        'bpa': '',
        'movil': '51234567',
        'titular': 'Jc Pérez',
      },
    ));
    await tester.pump();

    // El importe manda arriba: «Monto» va antes que la
    // primera fila de detalle.
    expect(
        tester.getTopLeft(find.text('Monto')).dy,
        lessThan(
            tester.getTopLeft(find.text('Fecha del pago')).dy));
    expect(find.text('Datos para transferir'), findsOneWidget);
    expect(find.text('9224 1299 7203 5419'), findsOneWidget);
    expect(find.textContaining('Móvil para confirmar: 51234567'),
        findsOneWidget);
    expect(find.text('Enviar por WhatsApp'), findsOneWidget);
    expect(find.text('Confirmar cobro'), findsOneWidget);
  });

  testWidgets('preview en efectivo: sin tarjeta de transferencia',
      (tester) async {
    await tester.pumpWidget(_preview(metodo: 'Efectivo'));
    await tester.pump();
    expect(find.text('Datos para transferir'), findsNothing);
    expect(find.text('Confirmar cobro'), findsOneWidget);
  });
}
