/// Gestión 1.48 · F3B-11 — Reservas: ancla de fecha y
/// detalle al tocar.
///
/// Contrato nuevo (ADJ_F3_AREA §2): la tarjeta lleva un
/// bloque-ancla de fecha a la izquierda (día grande, mes
/// y día de semana) que manda sobre la fecha de
/// creación; el distintivo de estado solo nace si el
/// estado no es el por defecto («solicitada»); tocar el
/// cuerpo abre la hoja de detalle con los mismos campos
/// y acciones.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/reservas.dart';

ReservaVista _reserva({required String estado}) => ReservaVista(
      id: 9,
      clienteId: 3,
      clienteNombre: 'Cliente Ancla',
      suplementoId: 5,
      suplementoNombre: 'Proteína X',
      // 20×20 T5 · m110-03: el default de ReservaVista
      // es fail-closed (false); la reserva de este test
      // SÍ vive en el espejo y lo declara.
      suplementoEnEspejo: true,
      cantidad: 2,
      precioUnitario: 100,
      precioVigente: 100,
      estado: estado,
      // 2026-12-07 fue lunes.
      creadaTs: '2026-12-07T09:30:00',
      expiraEn: null,
      notaResolucion: null,
    );

Widget _host(ReservaVista r, {VoidCallback? onConfirmar}) {
  return MaterialApp(
    home: Scaffold(
      body: TarjetaReserva(
        reserva: r,
        bloqueada: false,
        onConfirmar: onConfirmar ?? () {},
        onRechazar: () {},
        onCancelar: () {},
        onCobrar: () {},
      ),
    ),
  );
}

void main() {
  group('F3B-11 · helpers puros', () {
    test('la fecha ancla sale de la creación', () {
      final f = fechaAnclaReserva(_reserva(estado: 'solicitada'));
      expect(f, isNotNull);
      expect(f!.day, 7);
      expect(f.month, 12);
      expect(nombreDiaSemanaReserva(f), 'lunes');
      expect(nombreMesCortoReserva(f), 'dic');
    });

    test('sin fecha parseable no hay ancla', () {
      const r = ReservaVista(
        id: 1,
        clienteId: 1,
        clienteNombre: 'X',
        suplementoId: 1,
        suplementoNombre: 'Y',
        cantidad: 1,
        precioUnitario: 10,
        precioVigente: 10,
        estado: 'solicitada',
        creadaTs: '',
        expiraEn: null,
        notaResolucion: null,
      );
      expect(fechaAnclaReserva(r), isNull);
    });

    test('el distintivo solo nace fuera del estado por defecto', () {
      expect(muestraDistintivoEstadoReserva('solicitada'), isFalse);
      expect(muestraDistintivoEstadoReserva('reservada'), isTrue);
      expect(muestraDistintivoEstadoReserva('vencida'), isTrue);
      expect(muestraDistintivoEstadoReserva('cobrada'), isTrue);
    });
  });

  group('F3B-11 · tarjeta', () {
    testWidgets('ancla visible y sin chip en el estado por defecto',
        (tester) async {
      await tester.pumpWidget(_host(_reserva(estado: 'solicitada')));
      await tester.pump();
      expect(find.text('7'), findsOneWidget,
          reason: 'el día grande del bloque-ancla');
      expect(find.text('dic'), findsOneWidget);
      expect(find.text('lunes'), findsOneWidget);
      expect(find.text('Solicitada'), findsNothing,
          reason: 'el estado por defecto no lleva distintivo');
    });

    testWidgets('la reservada sí lleva su distintivo', (tester) async {
      await tester.pumpWidget(_host(_reserva(estado: 'reservada')));
      await tester.pump();
      expect(find.text('Reservada'), findsWidgets);
    });

    testWidgets('tocar el cuerpo abre el detalle con sus acciones',
        (tester) async {
      var confirmada = false;
      await tester.pumpWidget(_host(
        _reserva(estado: 'solicitada'),
        onConfirmar: () => confirmada = true,
      ));
      await tester.pump();
      await tester.tap(find.text('Cliente Ancla'));
      await tester.pumpAndSettle();
      expect(find.text('Producto'), findsOneWidget,
          reason: 'la hoja de detalle pinta sus campos');
      // La tarjeta también enseña «2 × Proteína X»: con la
      // hoja abierta el texto vive dos veces (tarjeta y
      // detalle, los mismos campos).
      expect(find.text('2 × Proteína X'), findsWidgets);
      await tester.tap(find.text('Confirmar').last);
      await tester.pumpAndSettle();
      expect(confirmada, isTrue,
          reason: 'la acción del detalle es la de la tarjeta');
    });
  });
}
