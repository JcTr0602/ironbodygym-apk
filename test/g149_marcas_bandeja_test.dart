/// MV (línea tras la 1.48): la bandeja «Marcas por
/// verificar» — el servicio contra su costura (las RPC
/// `admin_verificaciones_marca_pendientes` /
/// `admin_rechazar_marca`, con la guarda de personal en el
/// servidor) y la pantalla: pinta la cola de todos los
/// clientes, verifica con confirmación, rechaza con
/// motivo obligatorio, y un error jamás se pinta como una
/// cola vacía.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/marcas_cliente.dart';
import 'package:ironbody_gym/ui/bandeja_marcas.dart';

Future<void> _asentar(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Map<String, dynamic> _filaPendiente({
  required int solicitudId,
  required int marcaId,
  String cliente = 'Ana Pérez',
  String ejercicio = 'Sentadilla',
  double peso = 100,
}) =>
    {
      'solicitud_id': solicitudId,
      'marca_id': marcaId,
      'cliente_id': 11,
      'cliente_nombre': cliente,
      'cliente_telefono': '53112233',
      'ejercicio_id': 7,
      'ejercicio_nombre': ejercicio,
      'peso': peso,
      'fecha': '2026-12-05',
      'solicitada_en': '2026-12-06T10:00:00+00:00',
    };

Map<String, dynamic> _filaServidor(int id) => {
      'id': id,
      'ejercicio_id': 7,
      'ejercicio_nombre': 'Sentadilla',
      'peso': 100,
      'fecha': '2026-12-05',
      'verificada': true,
      'verificada_por': 'Gabriel',
      'verificada_rol': 'entrenador',
      'verificada_en': '2026-12-06T15:04:00+00:00',
    };

void main() {
  group('MV · servicio (costura RPC)', () {
    test('pendientes pide la cola y la parsea', () async {
      String? rpcVisto;
      final svc = MarcasClienteService(rpcParaTest: (rpc, params) async {
        rpcVisto = rpc;
        return {
          'ok': true,
          'solicitudes': [
            _filaPendiente(solicitudId: 1, marcaId: 21),
            _filaPendiente(
                solicitudId: 2,
                marcaId: 22,
                cliente: 'Luis Díaz',
                ejercicio: 'Peso muerto',
                peso: 180),
          ],
        };
      });
      final cola = await svc.pendientes();
      expect(rpcVisto, 'admin_verificaciones_marca_pendientes');
      expect(cola.map((s) => s.marcaId), [21, 22]);
      expect(cola[0].clienteNombre, 'Ana Pérez');
      expect(cola[1].peso, 180.0);
      expect(cola[0].solicitadaEn, isNotNull);
    });

    test('pendientes con respuesta malformada es error, nunca vacío',
        () async {
      final svc = MarcasClienteService(
          rpcParaTest: (rpc, params) async => {'ok': true});
      await expectLater(svc.pendientes(), throwsStateError);
    });

    test('rechazar manda marca y motivo y parsea la resolución',
        () async {
      String? rpcVisto;
      Map<String, dynamic>? paramsVistos;
      final svc = MarcasClienteService(rpcParaTest: (rpc, params) async {
        rpcVisto = rpc;
        paramsVistos = params;
        return {
          'ok': true,
          'ya_rechazada': false,
          'solicitud_id': 1,
          'motivo': 'No la presenció ningún entrenador',
          'resuelta_por': 'Gabriel',
          'resuelta_rol': 'entrenador',
          'resuelta_en': '2026-12-06T15:04:00+00:00',
        };
      });
      final r = await svc.rechazar(21, 'No la presenció ningún entrenador');
      expect(rpcVisto, 'admin_rechazar_marca');
      expect(paramsVistos, {
        'p_marca_id': 21,
        'p_motivo': 'No la presenció ningún entrenador',
      });
      expect(r.yaRechazada, isFalse);
      expect(r.resueltaPor, 'Gabriel');
    });

    test('rechazar con deniego de negocio lanza el código', () async {
      final svc = MarcasClienteService(rpcParaTest: (rpc, params) async {
        return {'ok': false, 'error': 'MARCA_YA_VERIFICADA'};
      });
      await expectLater(
        svc.rechazar(21, 'motivo'),
        throwsA(isA<RechazoMarcaDenegado>()
            .having((e) => e.codigo, 'codigo', 'MARCA_YA_VERIFICADA')),
      );
    });
  });

  group('MV · la bandeja (widget)', () {
    MarcasClienteService servicioConCola(
        List<Map<String, dynamic>> cola) {
      return MarcasClienteService(rpcParaTest: (rpc, params) async {
        switch (rpc) {
          case 'admin_verificaciones_marca_pendientes':
            return {'ok': true, 'solicitudes': cola};
          case 'admin_verificar_marca':
            return {
              'ok': true,
              'ya_verificada': false,
              'marca': _filaServidor(params['p_marca_id'] as int),
            };
          case 'admin_rechazar_marca':
            return {
              'ok': true,
              'ya_rechazada': false,
              'motivo': params['p_motivo'],
              'resuelta_por': 'Gabriel',
              'resuelta_rol': 'entrenador',
              'resuelta_en': '2026-12-06T15:04:00+00:00',
            };
        }
        throw StateError('RPC inesperada: $rpc');
      });
    }

    testWidgets('pinta la cola con cliente, marca y peso',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: BandejaMarcasScreen(
            servicio: servicioConCola([
          _filaPendiente(solicitudId: 1, marcaId: 21),
          _filaPendiente(
              solicitudId: 2,
              marcaId: 22,
              cliente: 'Luis Díaz',
              ejercicio: 'Peso muerto',
              peso: 180),
        ])),
      ));
      await _asentar(tester);
      expect(find.text('Ana Pérez'), findsOneWidget);
      expect(find.text('Luis Díaz'), findsOneWidget);
      expect(find.text('100 kg'), findsOneWidget);
      expect(find.text('180 kg'), findsOneWidget);
      expect(find.text('Verificar'), findsNWidgets(2));
      expect(find.text('Rechazar'), findsNWidgets(2));
    });

    testWidgets('verificar con confirmación saca la fila de la cola',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: BandejaMarcasScreen(
            servicio: servicioConCola([
          _filaPendiente(solicitudId: 1, marcaId: 21),
        ])),
      ));
      await _asentar(tester);
      await tester.tap(find.text('Verificar'));
      await _asentar(tester);
      // El diálogo de confirmación de la casa.
      expect(find.text('Verificar marca'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Verificar'));
      await _asentar(tester);
      expect(find.text('Ana Pérez'), findsNothing);
      expect(find.text('Sin marcas por verificar'), findsOneWidget);
    });

    testWidgets('rechazar exige motivo y saca la fila de la cola',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: BandejaMarcasScreen(
            servicio: servicioConCola([
          _filaPendiente(solicitudId: 1, marcaId: 21),
        ])),
      ));
      await _asentar(tester);
      await tester.tap(find.text('Rechazar'));
      await _asentar(tester);
      expect(find.text('Rechazar verificación'), findsOneWidget);
      // Sin motivo, el botón de rechazar está deshabilitado.
      final boton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Rechazar'));
      expect(boton.onPressed, isNull);
      await tester.enterText(
          find.byType(TextField), 'No la presenció ningún entrenador');
      await _asentar(tester);
      final boton2 = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Rechazar'));
      expect(boton2.onPressed, isNotNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Rechazar'));
      await _asentar(tester);
      expect(find.text('Ana Pérez'), findsNothing);
      expect(find.text('Sin marcas por verificar'), findsOneWidget);
    });

    testWidgets('la cola vacía se dice', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: BandejaMarcasScreen(servicio: servicioConCola(const [])),
      ));
      await _asentar(tester);
      expect(find.text('Sin marcas por verificar'), findsOneWidget);
    });

    testWidgets('un error no se pinta como una cola vacía',
        (tester) async {
      final svcError = MarcasClienteService(
          rpcParaTest: (rpc, params) async =>
              throw StateError('respuesta malformada'));
      await tester.pumpWidget(MaterialApp(
        home: BandejaMarcasScreen(servicio: svcError),
      ));
      await _asentar(tester);
      expect(find.text('Sin marcas por verificar'), findsNothing);
      expect(find.textContaining('No se pudo consultar la cola'),
          findsOneWidget);
    });
  });
}
