/// 1.43 · PLAN-CIERRE: al guardar el plan de un CLIENTE
/// desde la app, su(s) solicitud(es) pendientes quedan
/// atendidas en el acto (antes el cierre lo hacía el
/// puente, tarde y fuera de la app).
///
/// Forma viva verificada el 2026-12-03 contra Supabase
/// (solo lectura, pg_get_functiondef e information_schema):
/// - privado.cliente_plan_solicitudes: cliente_id bigint,
///   invitado_id uuid, atendida boolean NOT NULL DEFAULT
///   false; pendiente = NOT COALESCE(atendida, false).
/// - public.guardar_plan_nutricional(p_cliente_id text,
///   p_contenido text) NO toca la tabla de solicitudes.
/// - public.guardar_plan_invitado SÍ hace el UPDATE
///   equivalente por invitado_id al guardar.
/// - public.plan_solicitud_marcar_atendida aún NO existe
///   en el servidor: su SQL preparado va con la entrega
///   de la 1.43 y la app la llama en best-effort.
///
/// Piezas probadas:
/// - PlanesSolicitudesService.marcarAtendidaCliente:
///   RPC y params exactos con el cliente correcto.
/// - intentarMarcarAtendidaCliente: best-effort — el
///   fallo (o la RPC ausente) no lanza, se registra y
///   devuelve false.
/// - ejecutarGuardadoPlan (editor): cliente → guardar y
///   después marcar; marca que lanza → el guardado se da
///   por bueno; guardado que falla → la marca ni se
///   intenta y el error se propaga; invitado → solo su
///   guardado, la marca nueva NUNCA se llama.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_solicitudes.dart';
import 'package:ironbody_gym/ui/editor_plan_nutricional.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('servicio · marcarAtendidaCliente (RPC inyectada)', () {
    test('llama a plan_solicitud_marcar_atendida con el '
        'cliente correcto', () async {
      String? nombreVisto;
      Map<String, dynamic>? paramsVistos;
      final svc = PlanesSolicitudesService(rpc: (nombre, params) async {
        nombreVisto = nombre;
        paramsVistos = params;
        return null;
      });
      await svc.marcarAtendidaCliente('31');
      expect(nombreVisto, 'plan_solicitud_marcar_atendida');
      expect(paramsVistos, {'p_cliente_id': '31'});
    });

    test('la forma cruda propaga el error de la RPC', () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('404: función no existe'));
      await expectLater(
          svc.marcarAtendidaCliente('31'), throwsException);
    });
  });

  group('servicio · intentarMarcarAtendidaCliente (best-effort)',
      () {
    test('éxito: devuelve true y no registra fallo', () async {
      var fallos = 0;
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async => null);
      final ok = await svc.intentarMarcarAtendidaCliente('31',
          registrarFallo: (_) => fallos++);
      expect(ok, isTrue);
      expect(fallos, 0);
    });

    test('fallo de la marca: NO lanza, registra y devuelve '
        'false (el guardado no se deshace)', () async {
      Object? registrado;
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('sin conexión'));
      final ok = await svc.intentarMarcarAtendidaCliente('31',
          registrarFallo: (e) => registrado = e);
      expect(ok, isFalse);
      expect(registrado, isNotNull);
      expect('$registrado', contains('sin conexión'));
    });
  });

  group('editor · ejecutarGuardadoPlan', () {
    test('cliente: guarda y DESPUÉS marca, con el cliente '
        'correcto y en ese orden', () async {
      final eventos = <String>[];
      await ejecutarGuardadoPlan(
        destino: const PlanDestinoCliente('31'),
        guardarCliente: (id) async => eventos.add('guardar:$id'),
        guardarInvitado: (id) async => eventos.add('invitado:$id'),
        marcarAtendidaCliente: (id) async =>
            eventos.add('marcar:$id'),
      );
      expect(eventos, ['guardar:31', 'marcar:31']);
    });

    test('cliente: si la marca LANZA, el guardado se da por '
        'bueno — no se propaga ni se deshace', () async {
      var guardo = false;
      Object? falloMarca;
      await ejecutarGuardadoPlan(
        destino: const PlanDestinoCliente('31'),
        guardarCliente: (id) async => guardo = true,
        guardarInvitado: (id) async =>
            fail('la vía cliente no guarda como invitado'),
        marcarAtendidaCliente: (id) async =>
            throw Exception('RPC aún no desplegada'),
        registrarFalloMarca: (e) => falloMarca = e,
      );
      expect(guardo, isTrue);
      expect(falloMarca, isNotNull);
    });

    test('cliente: si el GUARDADO falla, la marca ni se '
        'intenta y el error se propaga', () async {
      var marcas = 0;
      await expectLater(
        ejecutarGuardadoPlan(
          destino: const PlanDestinoCliente('31'),
          guardarCliente: (id) async =>
              throw Exception('guardar rebotó'),
          guardarInvitado: (id) async {},
          marcarAtendidaCliente: (id) async => marcas++,
        ),
        throwsException,
      );
      expect(marcas, 0);
    });

    test('invitado: solo su guardado — la marca nueva NO se '
        'llama (su RPC ya cierra en el servidor)', () async {
      final eventos = <String>[];
      await ejecutarGuardadoPlan(
        destino: const PlanDestinoInvitado('uuid-9'),
        guardarCliente: (id) async => eventos.add('cliente:$id'),
        guardarInvitado: (id) async => eventos.add('invitado:$id'),
        marcarAtendidaCliente: (id) async =>
            eventos.add('marcar:$id'),
      );
      expect(eventos, ['invitado:uuid-9']);
    });
  });

  group('cableado (fuente)', () {
    test('el editor guarda vía ejecutarGuardadoPlan y marca '
        'con el servicio best-effort', () {
      final editor = _src('lib/ui/editor_plan_nutricional.dart');
      expect(editor, contains('ejecutarGuardadoPlan('));
      expect(editor, contains('intentarMarcarAtendidaCliente'));
      expect(editor, contains("'guardar_plan_nutricional'"));
      expect(editor, contains("'guardar_plan_invitado'"));
    });

    test('el servicio nombra la RPC nueva y su UPDATE de '
        'referencia', () {
      final svc = _src('lib/planes_solicitudes.dart');
      expect(svc, contains("'plan_solicitud_marcar_atendida'"));
      expect(svc, contains("'p_cliente_id': clienteId"));
    });
  });
}
