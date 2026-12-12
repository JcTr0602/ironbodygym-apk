/// 1.39 · Argón M6 (Buzón) — tests CAZADORES de las
/// correcciones adjudicadas en
/// `cola-123/gestion/139_argon_buzon/ADJUDICACION_M6.md`.
/// Cada grupo nombra su hallazgo y cada test fallaba
/// contra el árbol base (integra-139 @ afdbf99) por la
/// razón que su comentario dice; con la corrección, pasa.
///
/// M6-01 era FALSO como bloqueante (el servidor vivo sí
/// caduca los reportes Plus a las 24 h): aquí solo se
/// caza el RESIDUO de app adjudicado (con la tarjeta
/// abierta tras cruzar las 24 h, decidir refresca antes
/// y no encola contra un reporte ya vencido).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/conciliacion.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:ironbody_gym/ui/reportes_plus.dart';
import 'package:ironbody_gym/ui/reservas.dart'
    show contarSolicitadasVisibles;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ---------------------------------------------------------------------------
// Arnés compartido (patrón gestion130_oleada2_adelantos_test)
// ---------------------------------------------------------------------------

String _jwtFalso(String email, int telegramId) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-0000000000dd',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion({
  required String email,
  required int telegramId,
}) async {
  final sesion = jsonEncode({
    'access_token': _jwtFalso(email, telegramId),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-0000000000dd',
      'aud': 'authenticated',
      'email': email,
      'app_metadata': {'telegram_id': telegramId, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  final db = await LocalDb.instance.db;
  for (final t in [
    'ops_queue',
    'solicitudes_adelanto',
    'pagos',
  ]) {
    try {
      await db.delete(t);
    } catch (_) {}
  }
  try {
    await db.delete('meta');
  } catch (_) {}
}

Future<void> _espejo(
    String tabla, Object id, Map<String, dynamic> data) async {
  final d = await LocalDb.instance.db;
  await d.insert(tabla, {
    'id': id,
    'data': jsonEncode(data),
    'sync_seq': 1,
  });
}

Future<void> _opCola({
  required String uuid,
  required String tipo,
  required String estado,
  required Map<String, dynamic> payload,
  int? telegramId,
  String? creadaTs,
  String? resultadoServidor,
}) async {
  final d = await LocalDb.instance.db;
  await d.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': tipo,
    'payload': jsonEncode(payload),
    'estado': estado,
    'creada_ts': creadaTs ?? '2026-11-20T10:00:00.000',
    if (telegramId != null) 'telegram_id': telegramId,
    if (resultadoServidor != null)
      'resultado_servidor': resultadoServidor,
  });
}

Map<String, dynamic> _filaSolicitud({
  String id = 's1',
  int tid = 111,
  String estado = 'pendiente',
}) =>
    {
      'id': id,
      'entrenador_telegram_id': tid,
      'entrenador_nombre': 'Gabriel',
      'monto': 500,
      'motivo': 'almuerzo',
      'estado': estado,
      'creado_en': '2026-11-20T09:00:00.000',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    final docs = await Directory.systemTemp.createTemp('m6_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
  });

  // -------------------------------------------------------------------------
  group('M6-02 puro · overlay de resoluciones (solicitudesConResoluciones)',
      () {
    SolicitudAdelanto sol({String estado = 'pendiente'}) =>
        SolicitudAdelanto(
          id: 's1',
          monto: 500,
          motivo: 'almuerzo',
          estado: estado,
        );

    Map<String, dynamic> opRes({
      String estado = 'pendiente',
      String decision = 'aprobado',
      String solId = 's1',
      String creada = '2026-11-20T10:00:00.000',
      String? resultado,
    }) =>
        {
          'tipo': 'resolver_solicitud_adelanto',
          'estado': estado,
          'op_uuid': 'u-$creada-$estado',
          'creada_ts': creada,
          'payload': jsonEncode({
            'solicitud_id': solId,
            'decision': decision,
            if (decision == 'aprobado') 'destino': 'nomina',
            if (decision == 'rechazado') 'motivo': 'sin fondo',
          }),
          if (resultado != null) 'resultado_servidor': resultado,
        };

    test('op encolada: la fila sigue pendiente y la decisión '
        'se ve como overlay, no como estado', () {
      final out = solicitudesConResoluciones(
        espejo: [sol()],
        opsResolucion: [opRes()],
      );
      expect(out.single.estado, 'pendiente',
          reason: 'el espejo NO se sobrescribe con el final');
      expect(out.single.estadoOpResolucion, 'encolada');
      expect(out.single.decisionOpResolucion, 'aprobado');
    });

    test('op en error: overlay error (aún no es un hecho)', () {
      final out = solicitudesConResoluciones(
        espejo: [sol()],
        opsResolucion: [opRes(estado: 'error')],
      );
      expect(out.single.estado, 'pendiente');
      expect(out.single.estadoOpResolucion, 'error');
    });

    test('op rechazada por el servidor: overlay rechazada '
        'con su motivo y la fila intacta', () {
      final out = solicitudesConResoluciones(
        espejo: [sol()],
        opsResolucion: [
          opRes(
            estado: 'rechazada',
            resultado: jsonEncode(
                {'error': 'La solicitud ya fue resuelta'}),
          ),
        ],
      );
      expect(out.single.estado, 'pendiente');
      expect(out.single.estadoOpResolucion, 'rechazada');
      expect(out.single.motivoOpResolucion,
          'La solicitud ya fue resuelta');
    });

    test('op aplicada: sin overlay (manda el espejo)', () {
      final out = solicitudesConResoluciones(
        espejo: [sol(estado: 'aprobado')],
        opsResolucion: [opRes(estado: 'aplicada')],
      );
      expect(out.single.estadoOpResolucion, isNull);
    });

    test('varias ops: manda la última por creada_ts', () {
      final out = solicitudesConResoluciones(
        espejo: [sol()],
        opsResolucion: [
          opRes(
              estado: 'rechazada',
              creada: '2026-11-20T09:00:00.000',
              resultado: jsonEncode({'error': 'viejo'})),
          opRes(estado: 'pendiente', creada: '2026-11-20T11:00:00.000'),
        ],
      );
      expect(out.single.estadoOpResolucion, 'encolada');
    });

    test('op de una solicitud que no está en el espejo: se '
        'ignora sin romper', () {
      final out = solicitudesConResoluciones(
        espejo: [sol()],
        opsResolucion: [opRes(solId: 'otra')],
      );
      expect(out.single.estadoOpResolucion, isNull);
    });
  });

  // -------------------------------------------------------------------------
  group('M6-02 puro · pedidos rechazados en solicitudesConPendientes',
      () {
    Map<String, dynamic> opPed({
      String uuid = 'u1',
      String creada = '2026-11-20T10:00:00.000',
      String? resultado,
    }) =>
        {
          'tipo': 'solicitar_adelanto',
          'estado': 'rechazada',
          'op_uuid': uuid,
          'creada_ts': creada,
          'telegram_id': 111,
          'payload': jsonEncode({'monto': 500, 'motivo': 'almuerzo'}),
          if (resultado != null) 'resultado_servidor': resultado,
        };

    test('la rechazada reciente SE VE como rechazada con el '
        'motivo del servidor (antes desaparecía en silencio)',
        () {
      final out = solicitudesConPendientes(
        espejo: const [],
        opsPendientes: const [],
        opsRechazadas: [
          opPed(
              resultado:
                  jsonEncode({'error': 'Monto fuera de rango'})),
        ],
        ahora: DateTime.parse('2026-11-21T10:00:00.000'),
      );
      expect(out, hasLength(1));
      expect(out.single.estado, 'rechazada');
      expect(out.single.motivoResolucion, 'Monto fuera de rango');
      expect(out.single.monto, 500);
    });

    test('la rechazada vieja (>30 días) ya no se enseña', () {
      final out = solicitudesConPendientes(
        espejo: const [],
        opsPendientes: const [],
        opsRechazadas: [
          opPed(creada: '2026-10-01T10:00:00.000'),
        ],
        ahora: DateTime.parse('2026-11-21T10:00:00.000'),
      );
      expect(out, isEmpty);
    });

    test('si el op_uuid ya aterrizó en el espejo, no fue '
        'rechazo: no se duplica', () {
      final out = solicitudesConPendientes(
        espejo: const [
          SolicitudAdelanto(
            id: 's9',
            monto: 500,
            motivo: 'almuerzo',
            estado: 'pendiente',
            opUuid: 'u1',
          ),
        ],
        opsPendientes: const [],
        opsRechazadas: [opPed()],
        ahora: DateTime.parse('2026-11-21T10:00:00.000'),
      );
      expect(out, hasLength(1));
      expect(out.single.id, 's9');
    });
  });

  // -------------------------------------------------------------------------
  group('M6-02 servicio · resolver sin escritura optimista', () {
    final svc = SolicitudesAdelantoService.instance;

    setUp(() async {
      await _bdVacia();
      await _fijarSesion(
          email: 'jctr0602@ironbody.gym', telegramId: 735772141);
    });

    test('resolver encola y NO toca el espejo; la bandeja '
        'enseña la decisión como overlay encolada', () async {
      await _espejo('solicitudes_adelanto', 's1', _filaSolicitud());
      final s = SolicitudAdelanto.fromMirror(_filaSolicitud());
      await svc.resolver(solicitud: s, aprobar: true);
      // El espejo sigue diciendo la verdad vieja…
      final filas =
          await LocalDb.instance.allMirror('solicitudes_adelanto');
      expect(filas.single['estado'], 'pendiente',
          reason: 'sin escritura optimista: si el servidor '
              'rechaza, nada queda falseado');
      // …y la cola lleva la decisión.
      final ops = await LocalDb.instance
          .opsDeTipo('resolver_solicitud_adelanto');
      expect(ops, hasLength(1));
      final dueno = await svc.todasParaDueno();
      expect(dueno.single.estado, 'pendiente');
      expect(dueno.single.estadoOpResolucion, 'encolada');
      expect(dueno.single.decisionOpResolucion, 'aprobado');
    });

    test('resolver dos veces la misma: la segunda rebota '
        '(ya hay una decisión viva)', () async {
      await _espejo('solicitudes_adelanto', 's1', _filaSolicitud());
      final s = SolicitudAdelanto.fromMirror(_filaSolicitud());
      await svc.resolver(solicitud: s, aprobar: true);
      Object? err;
      try {
        await svc.resolver(
            solicitud: s, aprobar: false, motivo: 'cambio');
      } catch (e) {
        err = e;
      }
      expect(err, isNotNull);
      expect('$err', contains('esperando sincronización'));
      final ops = await LocalDb.instance
          .opsDeTipo('resolver_solicitud_adelanto');
      expect(ops, hasLength(1));
    });

    test('1.50 A2-17·C: dos resolver CONCURRENTES de la misma '
        'solicitud encolan una sola decisión', () async {
      await _espejo('solicitudes_adelanto', 's1', _filaSolicitud());
      final s = SolicitudAdelanto.fromMirror(_filaSolicitud());
      final resultados = await Future.wait([
        () async {
          try {
            await svc.resolver(solicitud: s, aprobar: true);
            return null;
          } catch (e) {
            return e;
          }
        }(),
        () async {
          try {
            await svc.resolver(
                solicitud: s, aprobar: false, motivo: 'cambio');
            return null;
          } catch (e) {
            return e;
          }
        }(),
      ]);
      final ops = await LocalDb.instance
          .opsDeTipo('resolver_solicitud_adelanto');
      expect(ops, hasLength(1),
          reason: 'chequeo+encolado en una transacción: la segunda '
              'resolución ve la primera ya encolada');
      expect(resultados.where((e) => e != null), hasLength(1));
    });

    test('resolver sobre una ya resuelta rebota', () async {
      await _espejo('solicitudes_adelanto', 's1',
          _filaSolicitud(estado: 'aprobado'));
      final s = SolicitudAdelanto.fromMirror(
          _filaSolicitud(estado: 'aprobado'));
      Object? err;
      try {
        await svc.resolver(solicitud: s, aprobar: true);
      } catch (e) {
        err = e;
      }
      expect(err, isNotNull);
      expect('$err', contains('ya no está pendiente'));
    });

    test('si el servidor RECHAZA la op, la fila vuelve '
        'accionable con el motivo y se puede re-decidir',
        () async {
      await _espejo('solicitudes_adelanto', 's1', _filaSolicitud());
      final s = SolicitudAdelanto.fromMirror(_filaSolicitud());
      await svc.resolver(solicitud: s, aprobar: true);
      final d = await LocalDb.instance.db;
      await d.update(
          'ops_queue',
          {
            'estado': 'rechazada',
            'resultado_servidor':
                jsonEncode({'error': 'Saldo insuficiente'}),
          },
          where: 'tipo = ?',
          whereArgs: ['resolver_solicitud_adelanto']);
      final dueno = await svc.todasParaDueno();
      expect(dueno.single.estado, 'pendiente');
      expect(dueno.single.estadoOpResolucion, 'rechazada');
      expect(dueno.single.motivoOpResolucion, 'Saldo insuficiente');
      // Re-decidir ya no rebota por «decisión viva».
      await svc.resolver(
          solicitud: s, aprobar: false, motivo: 'sin fondo');
      final vivas = await LocalDb.instance.opsDeTipo(
          'resolver_solicitud_adelanto',
          estados: const ['pendiente', 'enviada', 'error']);
      expect(vivas, hasLength(1));
    });
  });

  // -------------------------------------------------------------------------
  group('M6-02 servicio · mias() y pedir() del entrenador', () {
    final svc = SolicitudesAdelantoService.instance;

    setUp(() async {
      await _bdVacia();
      await _fijarSesion(
          email: 'gabriel@ironbody.gym', telegramId: 111);
    });

    test('mias: mi pedido RECHAZADO por el servidor se ve '
        'con su motivo; el ajeno no', () async {
      await _opCola(
        uuid: 'u-rech-mia',
        tipo: 'solicitar_adelanto',
        estado: 'rechazada',
        payload: {'monto': 500, 'motivo': 'almuerzo'},
        telegramId: 111,
        creadaTs: DateTime.now().toIso8601String(),
        resultadoServidor:
            jsonEncode({'error': 'Datos inválidos'}),
      );
      await _opCola(
        uuid: 'u-rech-ajena',
        tipo: 'solicitar_adelanto',
        estado: 'rechazada',
        payload: {'monto': 700, 'motivo': 'taxi'},
        telegramId: 222,
        creadaTs: DateTime.now().toIso8601String(),
        resultadoServidor: jsonEncode({'error': 'ajeno'}),
      );
      final mias = await svc.mias();
      expect(mias, hasLength(1));
      expect(mias.single.estado, 'rechazada');
      expect(mias.single.motivoResolucion, 'Datos inválidos');
    });

    test('pedir: una op propia en ERROR no traga el pedido '
        'nuevo (antes la deduplicación la contaba viva)',
        () async {
      await _opCola(
        uuid: 'u-error',
        tipo: 'solicitar_adelanto',
        estado: 'error',
        payload: {'monto': 500, 'motivo': 'almuerzo'},
        telegramId: 111,
      );
      await svc.pedir(monto: 500, motivo: 'almuerzo');
      final ops = await LocalDb.instance.opsDeTipo(
          'solicitar_adelanto',
          estados: const ['pendiente', 'enviada', 'error']);
      expect(ops, hasLength(2),
          reason: 'la de error queda para el motor y la '
              'nueva nace: el pedido no se pierde en silencio');
    });

    test('pedir: la op idéntica de OTRO entrenador no '
        'bloquea la mía (teléfono compartido)', () async {
      await _opCola(
        uuid: 'u-ajena',
        tipo: 'solicitar_adelanto',
        estado: 'pendiente',
        payload: {'monto': 500, 'motivo': 'almuerzo'},
        telegramId: 222,
      );
      await svc.pedir(monto: 500, motivo: 'almuerzo');
      final ops = await LocalDb.instance
          .opsDeTipo('solicitar_adelanto');
      expect(ops, hasLength(2));
    });

    test('pedir: mi op idéntica VIVA sí deduplica (doble '
        'toque)', () async {
      await _opCola(
        uuid: 'u-mia',
        tipo: 'solicitar_adelanto',
        estado: 'pendiente',
        payload: {'monto': 500, 'motivo': 'almuerzo'},
        telegramId: 111,
      );
      await svc.pedir(monto: 500, motivo: 'almuerzo');
      final ops = await LocalDb.instance
          .opsDeTipo('solicitar_adelanto');
      expect(ops, hasLength(1));
    });
  });

  // -------------------------------------------------------------------------
  group('M6-04 · conciliación: validaciones y marcas con '
      'estado de op', () {
    final svc = ConciliacionService.instance;

    setUp(() async {
      await _bdVacia();
      ConciliacionService.duenoParaTest = () => true;
      final db = LocalDb.instance;
      await db.upsertMirror('pagos', 1, {
        'id': 1,
        'metodo': 'transferencia',
        'conciliacion': 'pendiente',
        'monto': 2500,
        'fecha': '2026-11-20',
        'registrado_por': 111,
      }, 1);
    });

    tearDown(() {
      ConciliacionService.duenoParaTest = null;
    });

    test('marcar sin ser dueño rebota en el servicio',
        () async {
      ConciliacionService.duenoParaTest = () => false;
      await expectLater(
        svc.marcar(
            pagoId: 1,
            estado: 'comprobada',
            estadoEsperado: 'pendiente'),
        throwsA(isA<StateError>()),
      );
    });

    test('marcar con destino «pendiente» rebota (desmarcar '
        'sin rastro)', () async {
      await expectLater(
        svc.marcar(
            pagoId: 1,
            estado: 'pendiente',
            estadoEsperado: 'problema'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('marcar desde una comprobada rebota', () async {
      await expectLater(
        svc.marcar(
            pagoId: 1,
            estado: 'problema',
            estadoEsperado: 'comprobada',
            nota: 'x'),
        throwsA(isA<StateError>()),
      );
    });

    test('marca VIVA: el destino viste el estado y la op '
        'se expone como pendiente', () async {
      await _opCola(
        uuid: 'u-marca-viva',
        tipo: 'marcar_conciliacion',
        estado: 'pendiente',
        payload: {
          'pago_id': 1,
          'estado': 'comprobada',
          'estado_esperado': 'pendiente',
        },
      );
      final filas = await svc.transferencias();
      expect(filas.single['_conciliacion'], 'comprobada');
      expect(filas.single['_conciliacionEnCola'], isTrue);
      expect(filas.single['_conciliacionEstadoOp'], 'pendiente');
      expect(
          filas.single['_conciliacionDestinoEnCola'], 'comprobada');
    });

    test('marca en ERROR: la fila conserva su estado real '
        '(no sale «resuelta») y expone el error', () async {
      await _opCola(
        uuid: 'u-marca-error',
        tipo: 'marcar_conciliacion',
        estado: 'error',
        payload: {
          'pago_id': 1,
          'estado': 'comprobada',
          'estado_esperado': 'pendiente',
        },
        resultadoServidor: jsonEncode({'error': 'CAS falló'}),
      );
      final filas = await svc.transferencias();
      expect(filas.single['_conciliacion'], 'pendiente',
          reason: 'antes el destino vestía el estado y la '
              'fila salía en «Resueltas» con chip verde');
      expect(filas.single['_conciliacionEstadoOp'], 'error');
      expect(filas.single['_conciliacionEnCola'], isTrue);
      expect(filas.single['_conciliacionErrorOp'], 'CAS falló');
    });

    test('marca RECHAZADA por el servidor: no viste el '
        'destino ni bloquea una marca nueva', () async {
      await _opCola(
        uuid: 'u-marca-rech',
        tipo: 'marcar_conciliacion',
        estado: 'rechazada',
        payload: {
          'pago_id': 1,
          'estado': 'comprobada',
          'estado_esperado': 'pendiente',
        },
        resultadoServidor:
            jsonEncode({'error': 'El estado ya cambió'}),
      );
      final filas = await svc.transferencias();
      expect(filas.single['_conciliacion'], 'pendiente');
      expect(filas.single['_conciliacionEstadoOp'], 'rechazada');
      expect(filas.single['_conciliacionEnCola'], isNot(isTrue));
      expect(filas.single['_conciliacionErrorOp'],
          'El estado ya cambió');
    });
  });

  // -------------------------------------------------------------------------
  group('M6-05 puro · anuncioReflejaGuardado compara TODO',
      () {
    AnuncioAdmin anuncio({
      String? titulo = 'Aviso',
      String cuerpo = 'Cuerpo',
      String audiencia = 'especificos',
      List<int> ids = const [3, 5],
      bool descartable = true,
      String? desde = '2026-11-20T05:00:00.000Z',
      String? hasta,
      bool activo = true,
    }) =>
        AnuncioAdmin(
          id: 7,
          titulo: titulo,
          cuerpoMd: cuerpo,
          audiencia: audiencia,
          clienteIds: ids,
          descartable: descartable,
          desde: desde,
          hasta: hasta,
          activo: activo,
          creadoEn: '2026-11-19T00:00:00Z',
          actualizadoEn: '2026-11-19T00:00:00Z',
        );

    DatosAnuncio datos({
      String? titulo = 'Aviso',
      String cuerpo = 'Cuerpo',
      String audiencia = 'especificos',
      List<int> ids = const [5, 3],
      bool descartable = true,
      bool activo = true,
    }) =>
        DatosAnuncio(
          id: 7,
          titulo: titulo,
          cuerpoMd: cuerpo,
          audiencia: audiencia,
          clienteIds: ids,
          descartable: descartable,
          desdeHabana: null,
          hastaHabana: null,
          activo: activo,
        );

    bool refleja(AnuncioAdmin a, DatosAnuncio d,
            {String? desdeIso = '2026-11-20T00:00:00-05:00',
            String? hastaIso}) =>
        anuncioReflejaGuardado(
          actual: a,
          enviado: d,
          desdeIsoEnviado: desdeIso,
          hastaIsoEnviado: hastaIso,
        );

    test('todo igual (ventana = mismo instante, otra '
        'escritura; ids en otro orden): refleja', () {
      expect(refleja(anuncio(), datos()), isTrue);
    });

    test('audiencia distinta: NO refleja (antes solo se '
        'miraban cuerpo+activo)', () {
      expect(refleja(anuncio(audiencia: 'todos'), datos()),
          isFalse);
    });

    test('título distinto: NO refleja', () {
      expect(refleja(anuncio(titulo: 'Otro'), datos()), isFalse);
    });

    test('destinatarios distintos: NO refleja', () {
      expect(refleja(anuncio(ids: const [3]), datos()), isFalse);
    });

    test('descartable distinto: NO refleja', () {
      expect(
          refleja(anuncio(descartable: false), datos()), isFalse);
    });

    test('activo distinto: NO refleja', () {
      expect(refleja(anuncio(activo: false), datos()), isFalse);
    });

    test('ventana en otro instante: NO refleja', () {
      expect(
          refleja(anuncio(), datos(),
              desdeIso: '2026-11-21T00:00:00-05:00'),
          isFalse);
    });

    test('ventana corrupta en la fila contra ventana '
        'válida enviada: NO refleja', () {
      expect(refleja(anuncio(desde: 'no-es-fecha'), datos()),
          isFalse);
    });

    test('sin ventana en ambos lados: refleja', () {
      expect(
          refleja(anuncio(desde: null), datos(), desdeIso: null),
          isTrue);
    });

    test('fila sin ventana contra enviada con ventana: NO '
        'refleja', () {
      expect(refleja(anuncio(desde: null), datos()), isFalse);
    });
  });

  // -------------------------------------------------------------------------
  group('M6-07 · parseAnunciosAdmin conserva la ventana '
      'cruda', () {
    test('hasta ilegible se CONSERVA (no se traga a null): '
        'la tarjeta puede avisar y el editor bloquear', () {
      final lista = parseAnunciosAdmin({
        'ok': true,
        'anuncios': [
          {
            'id': 1,
            'cuerpo_md': 'sucio',
            'desde': '',
            'hasta': 'no-es-fecha',
          },
          {
            'id': 2,
            'cuerpo_md': 'limpio',
            'desde': '2026-11-01T05:00:00Z',
            'hasta': null,
          },
        ],
      });
      expect(lista, hasLength(2));
      expect(lista[0].desde, isNull,
          reason: 'vacío sigue siendo sin ventana');
      expect(lista[0].hasta, 'no-es-fecha',
          reason: 'antes entraba null y la corrupción era '
              'indistinguible de «sin ventana»');
      expect(lista[1].desde, '2026-11-01T05:00:00Z');
    });
  });

  // -------------------------------------------------------------------------
  group('M6-09 puro · contarSolicitadasVisibles sin '
      'vencidas', () {
    final reservas = <Map<String, dynamic>>[
      {
        'estado': 'solicitada',
        'cliente_id': 1,
        'expira_en': '2026-11-20T10:00:00Z',
      },
      {
        'estado': 'solicitada',
        'cliente_id': 1,
        'expira_en': '2026-11-22T10:00:00Z',
      },
      {'estado': 'solicitada', 'cliente_id': 1},
      {
        'estado': 'reservada',
        'cliente_id': 1,
        'expira_en': '2026-11-20T10:00:00Z',
      },
    ];
    final clientes = <Map<String, dynamic>>[
      {'id': 1},
    ];

    test('con ahora: la vencida no cuenta (la insignia '
        'cuadra con la bandeja)', () {
      expect(
        contarSolicitadasVisibles(reservas, clientes,
            ahora: DateTime.utc(2026, 11, 21, 10)),
        2,
      );
    });

    test('sin ahora: conteo histórico intacto', () {
      expect(contarSolicitadasVisibles(reservas, clientes), 3);
    });
  });

  // -------------------------------------------------------------------------
  group('M6-08 · AccionLoteInvitados: una ejecución a la '
      'vez', () {
    Map<String, dynamic> respLote() => {
          'ok': true,
          'accion': 'vida_extender',
          'aplicados': 1,
          'omitidos': 0,
          'fallidos': 0,
          'items': [
            {'id': 'a', 'ok': true, 'codigo': 'aplicada'},
          ],
        };

    test('la segunda ejecución en vuelo rebota y la guarda '
        'se libera al terminar', () async {
      final puerta = Completer<dynamic>();
      final svc = InvitadosService(
          rpc: (nombre, params) => puerta.future);
      final lote = AccionLoteInvitados();
      final primera = lote.ejecutar(svc,
          ids: const ['a'], accion: 'vida_extender', dias: 30);
      expect(lote.enVuelo, isTrue);
      await expectLater(
        lote.ejecutar(svc,
            ids: const ['b'], accion: 'vida_extender', dias: 30),
        throwsA(isA<StateError>()),
        reason: 'antes dos ejecuciones concurrentes se '
            'pisaban la huella y el op_id',
      );
      puerta.complete(respLote());
      await primera;
      expect(lote.enVuelo, isFalse);
      // Y una tercera ya puede correr.
      await lote.ejecutar(svc,
          ids: const ['a'], accion: 'vida_extender', dias: 30);
    });
  });

  // -------------------------------------------------------------------------
  group('M6-03/M6-08 widget · Invitados sin conexión y '
      'paginación', () {
    Future<void> drenar(WidgetTester tester,
        {int vueltas = 14, int ms = 120}) async {
      for (var i = 0; i < vueltas; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration(milliseconds: ms));
        });
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Map<String, dynamic> invJson(String id, String nombre) => {
          'id': id,
          'nombre': nombre,
          'telefono': '58112233',
          'estado': 'activo',
          'creado_en': '2026-11-01T10:00:00',
          'caduca_en': '2026-12-01T10:00:00',
          'dias_restantes': 24,
        };

    setUp(() async {
      await _bdVacia();
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = () async => 0;
    });

    tearDown(() {
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = null;
    });

    testWidgets(
        'M6-03: sin conexión, tocar la tarjeta ABRE el '
        'detalle cacheado (la banda lo promete)', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await InvitadosService().guardarCacheInvitados(
          resumen: null,
          listaTodos: [
            InvitadoResumen.fromJson(
                invJson('inv-1', 'Invitado Caché')),
          ],
        );
        await LocalDb.instance.guardarDetalleCacheInvitado(
          'inv-1',
          jsonEncode({
            'invitado': {
              'id': 'inv-1',
              'nombre': 'Invitado Caché',
              'telefono': '58112233',
              'estado': 'activo',
              'creado_en': '2026-11-01T10:00:00',
              'caduca_en': '2026-12-01T10:00:00',
            },
          }),
        );
      });
      ui_inv.servicioInvitadosParaTest = InvitadosService(
        rpc: (nombre, params) async =>
            throw const InvitadoError('RED', 'Sin conexión.'),
      );
      await tester.pumpWidget(
          const MaterialApp(home: ui_inv.InvitadosScreen()));
      await drenar(tester);
      expect(find.text('Invitado Caché'), findsWidgets);
      await tester.tap(find.text('Invitado Caché').first);
      await drenar(tester);
      expect(find.byType(ui_inv.InvitadoDetalleScreen),
          findsOneWidget,
          reason: 'antes el toque rebotaba con «el detalle '
              'no está disponible en modo lectura»');
      expect(
          find.textContaining('no está disponible en modo '
              'lectura'),
          findsNothing);
    });

    testWidgets(
        'M6-08: con 75 en el servidor y 50 cargados, '
        '«Ver más invitados» trae la segunda página', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final desdePedidos = <int>[];
      ui_inv.servicioInvitadosParaTest = InvitadosService(
        rpc: (nombre, params) async {
          if (nombre == 'invitados_listar') {
            final desde =
                (params?['p_desde'] as num?)?.toInt() ?? 0;
            desdePedidos.add(desde);
            const total = 75;
            final quedan = total - desde;
            final n = quedan > 50 ? 50 : quedan;
            return {
              'invitados': [
                for (var i = 0; i < n; i++)
                  invJson('inv-${desde + i + 1}',
                      'Invitado ${desde + i + 1}'),
              ],
            };
          }
          if (nombre == 'invitados_resumen') {
            return {
              'total': 75,
              'plus': 0,
              'plus_por_vencer': 0,
              'solicitudes': 0,
              'por_expirar': 0,
              'nuevos': 0,
            };
          }
          return {'ok': true};
        },
      );
      await tester.pumpWidget(
          const MaterialApp(home: ui_inv.InvitadosScreen()));
      await drenar(tester);
      // El pie vive tras las 50 tarjetas: el ListView
      // perezoso solo lo construye al desplazar hasta él.
      await tester.scrollUntilVisible(
          find.textContaining('Ver más invitados'), 600,
          scrollable: find.descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable)));
      await drenar(tester, vueltas: 4);
      expect(find.textContaining('Ver más invitados'),
          findsOneWidget,
          reason: 'antes la lista pedía solo la primera '
              'página y las filas 51+ eran inalcanzables');
      await tester.tap(find.textContaining('Ver más invitados'));
      await drenar(tester);
      expect(desdePedidos, contains(50));
      expect(find.textContaining('Ver más invitados'),
          findsNothing,
          reason: 'con las 75 cargadas el pie se retira');
    });
  });

  // -------------------------------------------------------------------------
  group('M6-01 residuo widget · Plus: decidir tras las '
      '24 h refresca antes', () {
    Map<String, dynamic> filaVieja() => {
          'id': 31,
          'invitado_id': 'inv-31',
          'nombre': 'Vieja Cotización',
          'telefono': '58190000',
          'monto_cup': 1000,
          'referencia': 'REF31',
          'banco': 'BANDEC',
          'creado_en': ahoraHabana()
              .subtract(const Duration(hours: 25))
              .toUtc()
              .toIso8601String(),
        };

    Future<bool> esperarTexto(WidgetTester tester, String texto,
        {int intentos = 14}) async {
      for (var i = 0; i < intentos; i++) {
        if (find.textContaining(texto).evaluate().isNotEmpty) {
          return true;
        }
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 350)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      return find.textContaining(texto).evaluate().isNotEmpty;
    }

    setUp(() async {
      await _bdVacia();
    });

    testWidgets(
        'si el refresco ya no trae el reporte, venció: se '
        'avisa y NO se abre el diálogo', (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var llamadas = 0;
      final svc = PlusReportesService(
        rpc: (nombre, params) async {
          llamadas++;
          // La primera lista lo trae (la tarjeta se abrió
          // con él); al refrescar, el servidor ya lo
          // caducó al listar y no viene.
          return llamadas == 1 ? [filaVieja()] : <dynamic>[];
        },
      );
      await tester.pumpWidget(MaterialApp(
        home: ReportesPlusScreen(servicio: svc, esDueno: true),
      ));
      expect(await esperarTexto(tester, 'Vieja Cotización'),
          isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(await esperarTexto(tester, 'ya venció (24 h)'),
          isTrue,
          reason: 'antes se abría el diálogo con el bypass '
              'de vencida y el intento se encolaba igual');
      expect(find.text('Confirmar pago App Plus'), findsNothing);
    });

    testWidgets(
        'si el refresco FALLA (sin red), el diálogo sí se '
        'abre: el servidor es el juez final', (tester) async {
      tester.view.physicalSize = const Size(1080, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var llamadas = 0;
      final svc = PlusReportesService(
        rpc: (nombre, params) async {
          llamadas++;
          if (llamadas == 1) return [filaVieja()];
          throw Exception('sin red');
        },
      );
      await tester.pumpWidget(MaterialApp(
        home: ReportesPlusScreen(servicio: svc, esDueno: true),
      ));
      expect(await esperarTexto(tester, 'Vieja Cotización'),
          isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(
          await esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
    });
  });
}
