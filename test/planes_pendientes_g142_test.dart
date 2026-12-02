/// 1.42 · PLANES-INICIO: solicitudes de plan nutricional
/// pendientes en Inicio (pieza pedida por Jc tras sufrir
/// el hueco en campo el 2026-12-02: un cliente pidió plan
/// dos veces y la app no lo anunció en ninguna parte).
///
/// - Parser de la RPC `plan_solicitudes_pendientes_listar`
///   (la fuente de siempre, privado.cliente_plan_
///   solicitudes, con la puerta de staff de
///   obtener_plan_cliente).
/// - Servicio con RPC inyectada (nombre, params, error).
/// - Pantalla: lista con nombre/tipo/fecha, vacío honesto,
///   error con reintento y navegación al editor vía el
///   gancho alAbrir con la solicitud correcta.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_solicitudes.dart';
import 'package:ironbody_gym/ui/planes_pendientes.dart';

Map<String, dynamic> _filaCliente() => {
      'id': 59,
      'cliente_id': 31,
      'invitado_id': null,
      'nombre': 'Carlos Manuel Castillo Segura',
      'tipo': null,
      'objetivo': 'Subir masa muscular',
      'creado_en': '2026-12-02T22:32:03+00:00',
    };

Map<String, dynamic> _filaInvitado() => {
      'id': 43,
      'cliente_id': null,
      'invitado_id': '85944d41-c40d-4d57-b455-804603bc8574',
      'nombre': 'Neovaldy Adrian González Pujol',
      'tipo': 'ajuste',
      'objetivo': null,
      'creado_en': '2026-12-02T01:06:48+00:00',
    };

PlanesSolicitudesService _svcCon(dynamic respuesta) =>
    PlanesSolicitudesService(rpc: (nombre, params) async {
      expect(nombre, 'plan_solicitudes_pendientes_listar');
      expect(params, {'p_limite': 50});
      return respuesta;
    });

void main() {
  group('parser de la RPC', () {
    test('parsea cliente e invitado con sus campos', () {
      final lista = parseSolicitudesPlanPendientes(
          [_filaCliente(), _filaInvitado()]);
      expect(lista.length, 2);
      final c = lista[0];
      expect(c.id, 59);
      expect(c.clienteId, 31);
      expect(c.esInvitado, isFalse);
      expect(c.nombre, 'Carlos Manuel Castillo Segura');
      expect(c.objetivo, 'Subir masa muscular');
      expect(c.creadoEn, isNotNull);
      final i = lista[1];
      expect(i.esInvitado, isTrue);
      expect(i.invitadoId, '85944d41-c40d-4d57-b455-804603bc8574');
      expect(i.clienteId, isNull);
    });

    test('una fila dañada se salta; la lista no se tumba', () {
      final lista = parseSolicitudesPlanPendientes([
        {'nombre': 'Sin id'},
        'no-es-mapa',
        _filaCliente(),
      ]);
      expect(lista.length, 1);
      expect(lista.single.id, 59);
    });

    test('null es lista vacía; otra forma es FALLO (nunca '
        'un cero fingido)', () {
      expect(parseSolicitudesPlanPendientes(null), isEmpty);
      expect(() => parseSolicitudesPlanPendientes({'ok': true}),
          throwsFormatException);
      expect(() => parseSolicitudesPlanPendientes('texto'),
          throwsFormatException);
    });

    test('rótulo del tipo: ajuste se nombra; vacío no pinta',
        () {
      expect(
          const SolicitudPlanPendiente(id: 1, nombre: 'A', tipo: 'ajuste')
              .rotuloTipo,
          'Ajuste de plan');
      expect(
          const SolicitudPlanPendiente(id: 1, nombre: 'A').rotuloTipo,
          isNull);
      expect(
          const SolicitudPlanPendiente(id: 1, nombre: 'A', tipo: 'nuevo')
              .rotuloTipo,
          'Nuevo');
    });

    test('la fila de Inicio solo existe con foto verificada '
        'y al menos una pendiente', () {
      expect(hayPlanesPendientes(null), isFalse,
          reason: 'sin lectura buena no se afirma nada');
      expect(hayPlanesPendientes(const []), isFalse);
      expect(
          hayPlanesPendientes(const [
            SolicitudPlanPendiente(id: 1, nombre: 'A')
          ]),
          isTrue);
    });
  });

  group('servicio', () {
    test('devuelve lo parseado de la RPC inyectada', () async {
      final lista = await _svcCon([_filaCliente()]).pendientes();
      expect(lista.length, 1);
      expect(lista.single.clienteId, 31);
    });

    test('el error de la RPC se propaga (el llamador lo '
        'marca «sin verificar»)', () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('sin conexión'));
      await expectLater(svc.pendientes(), throwsException);
    });
  });

  group('pantalla de pendientes', () {
    Future<void> montar(WidgetTester tester,
        PlanesSolicitudesService svc) async {
      await tester.pumpWidget(MaterialApp(
        home: PlanesPendientesScreen(servicio: svc),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('lista con conteo, nombres y clase',
        (tester) async {
      await montar(tester, _svcCon([_filaCliente(), _filaInvitado()]));
      expect(find.text('2 solicitudes sin atender'), findsOneWidget);
      expect(find.text('Carlos Manuel Castillo Segura'),
          findsOneWidget);
      expect(find.text('Neovaldy Adrian González Pujol'),
          findsOneWidget);
      expect(find.textContaining('Cliente'), findsWidgets);
      expect(find.textContaining('Invitado'), findsWidgets);
      expect(find.textContaining('Ajuste de plan'), findsOneWidget);
      expect(find.textContaining('Subir masa muscular'),
          findsOneWidget);
    });

    testWidgets('vacío honesto sin pendientes', (tester) async {
      await montar(tester, _svcCon(const []));
      expect(find.text('Sin solicitudes de plan pendientes'),
          findsOneWidget);
    });

    testWidgets('error con salida: aviso y Reintentar',
        (tester) async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('sin conexión'));
      await montar(tester, svc);
      expect(find.textContaining('No se pudieron cargar'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets('tocar una fila abre SU editor (gancho con '
        'la solicitud correcta)', (tester) async {
      SolicitudPlanPendiente? abierta;
      await tester.pumpWidget(MaterialApp(
        home: PlanesPendientesScreen(
          servicio: _svcCon([_filaCliente(), _filaInvitado()]),
          alAbrir: (ctx, s) async => abierta = s,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Neovaldy Adrian González Pujol'));
      await tester.pump();
      expect(abierta, isNotNull);
      expect(abierta!.id, 43);
      expect(abierta!.esInvitado, isTrue);
    });
  });
}
