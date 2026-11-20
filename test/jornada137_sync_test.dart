/// Jornada 1.37 · carril D — YUNQUE DE SINCRONIZACIÓN
/// (GUIONES.md §«Yunque de Sincronización», Y-1…Y-5).
///
/// Y-1…Y-3 re-verifican EN USO (ciclo real del motor contra
/// el doble en proceso, no la costura aislada de los tests
/// async01/02/03) las correcciones ASYNC-01/02/03 ya
/// integradas. Y-4 contrasta ASYNC-07…10 en uso real. Y-5
/// fija la idempotencia del re-POST contra el doble.
///
/// Alcance: todo local/doble. La convergencia en vivo
/// contra el servidor real es del banco Android (carril
/// siguiente), NO verificada aquí.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/diario_sync.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'jornada137_doble.dart';
import 'jornada_ayudas.dart';

final doble = DobleJ137();

Future<void> _bdFresca() async {
  await LocalDb.resetParaTest();
  final db = LocalDb.instance;
  await db.db;
  // Montaje declarado (como Y5): el doble no implementa la
  // RPC del manifiesto; la meta de hoy evita esa pierna,
  // que no es el objeto de este yunque.
  await db.setMeta('ultimo_manifiesto', hoyHabanaIso());
}

String _vieja() => DateTime.now()
    .subtract(const Duration(minutes: 10))
    .toIso8601String();

Future<void> _insertarEnviadaVieja(String uuid,
    {Map<String, dynamic>? payload}) async {
  final d = await LocalDb.instance.db;
  await d.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'pago_mensual',
    'payload': jsonEncode(payload ?? {'cliente_id': 7, 'monto': 2000}),
    'estado': 'enviada',
    'enviada_ts': _vieja(),
    'creada_ts': _vieja(),
  });
}

Future<String?> _estadoDe(String uuid) async {
  final d = await LocalDb.instance.db;
  final rows = await d.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

Map<String, dynamic> _filaOpServidor(String uuid) => {
      'op_uuid': uuid,
      'tipo': 'pago_mensual',
      'payload': {'cliente_id': 7, 'monto': 2000},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    const canalEventos = EventChannel('com.llfbandit.app_links/events');
    const canalMensajes =
        MethodChannel('com.llfbandit.app_links/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canalMensajes, (_) async => null);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await doble.arrancar();
    HttpOverrides.global = RedirigirDoble(doble.puerto);
    await Supabase.initialize(
      url: 'https://mjttljkfzntwnzgwjnkk.supabase.co',
      publishableKey: 'test-anon-key',
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'jctr0602@ironbody.gym',
      password: 'x',
    );
    await jornadaCargarRoboto();
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await doble.cerrar();
  });

  group('Y-1 · ASYNC-01 en uso (run forzado contra el doble)', () {
    test(
        'op enviada >120 s que el servidor YA aplicó: '
        '«Sincronizar ahora» la deja APLICADA, jamás '
        'pendiente ni cancelable', () async {
      await _bdFresca();
      doble.opsRecibidas.clear();
      doble.aplicaciones.clear();
      doble.postsPorUuid.clear();
      await _insertarEnviadaVieja('y1-aplicada');
      // El servidor la aplicó; la confirmación se perdió.
      doble.sembrarAplicadaEnServidor(_filaOpServidor('y1-aplicada'));

      final r = await SyncEngine.instance.run(forzar: true);
      expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      expect(await _estadoDe('y1-aplicada'), 'aplicada',
          reason: 'el barrido previo a la degradación la '
              'resolvió como aplicada');
      expect(await LocalDb.instance.cancelOp('y1-aplicada'), isFalse,
          reason: 'una op aplicada en el servidor nunca '
              'vuelve a ser cancelable en el teléfono');
      expect(doble.aplicaciones['y1-aplicada'], 1,
          reason: 'ni re-aplicada ni duplicada en el servidor');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'op enviada >120 s que el servidor NO conoce: se '
        'degrada, se re-sube y queda aplicada (una vez)',
        () async {
      await _bdFresca();
      doble.opsRecibidas.clear();
      doble.aplicaciones.clear();
      doble.postsPorUuid.clear();
      await _insertarEnviadaVieja('y1-perdida');

      final r = await SyncEngine.instance.run(forzar: true);
      expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      expect(await _estadoDe('y1-perdida'), 'aplicada',
          reason: 'degradada a pendiente y re-subida en la '
              'misma corrida forzada');
      expect(doble.postsPorUuid['y1-perdida'], 1);
      expect(doble.aplicaciones['y1-perdida'], 1);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'sin verificación posible (el servidor no responde '
        'NINGÚN canal de confirmación): NO se degrada '
        'ninguna', () async {
      await _bdFresca();
      await _insertarEnviadaVieja('y1-sinred');
      // La verificación tiene DOS canales (GET sync_ops y
      // la RPC en lote): hay que tumbar ambos para que la
      // verificación sea de verdad imposible. Con solo el
      // GET caído, la RPC confirma y la op queda aplicada
      // legítimamente (verificado en la primera corrida de
      // este carril: la op terminó 'aplicada' por la RPC).
      doble.failGetOps = true;
      doble.failRpcBatch = true;
      try {
        final r = await SyncEngine.instance.run(forzar: true);
        expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      } finally {
        doble.failGetOps = false;
        doble.failRpcBatch = false;
      }
      expect(await _estadoDe('y1-sinred'), 'enviada',
          reason: 'sin verificación no hay degradación: la '
              'op no se vuelve cancelable a ciegas');
      expect(await LocalDb.instance.cancelOp('y1-sinred'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('Y-3 · ASYNC-03 en uso (alcance contra el doble)', () {
    test(
        'push fallido + bajada del alcance limpia: el '
        'alcance NO sella «Sincronizado», queda parcial y '
        'el error de subida se persiste', () async {
      await _bdFresca();
      await LocalDb.instance.queueOp(
        opUuid: 'y3-op',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 7, 'monto': 2000, 'metodo': 'efectivo'},
      );
      doble.failPostOps = true;
      late ResultadoScopeDetallado r;
      try {
        r = await SyncEngine.instance
            .sincronizarScopeDetallado('clientes');
      } finally {
        doble.failPostOps = false;
      }
      expect(r.corrio, isTrue);
      expect(r.parcial, isTrue,
          reason: 'el alcance declara su verdad: la subida '
              'dejó la op sin subir');
      expect(r.fallidas, 0,
          reason: 'la bajada del alcance sí vino limpia: '
              'el parcial nace SOLO del push');
      expect(await LocalDb.instance.getMeta('last_sync_error'),
          'subida_incompleta',
          reason: 'el error de subida se persiste desde '
              'esta vía (antes no se persistía)');
      // El veredicto durable del alcance vive en el Diario
      // (el resumen del stream es efímero y en este arnés
      // lo pisan emisiones rezagadas de ciclos anteriores
      // del singleton: primera corrida del carril, el
      // stream traía «Sin cambios» de un run() previo).
      // El Diario dice: corrida del alcance PARCIAL, con
      // el motivo de la subida — nunca «completa».
      final historial = await DiarioSync.instance.historial();
      final corridaAlcance = historial.firstWhere(
          (c) => c.disparador == 'alcance:clientes',
          orElse: () => throw StateError(
              'sin corrida del alcance en el Diario'));
      expect(corridaAlcance.estado, EstadoCorrida.parcial,
          reason: 'el Diario no sella completa un alcance '
              'con la subida golpeada');
      expect(corridaAlcance.motivoNoSello,
          contains('subida incompleta'));
      expect(await _estadoDe('y3-op'), isNot('aplicada'));

      // Contraste: con el push sano, el MISMO alcance cierra
      // sin parcial y sin error persistido de subida. La op
      // golpeada quedó en 'error' con su backoff: se vence
      // a mano, como haría el paso del tiempo en el ciclo
      // siguiente real (el alcance no fuerza el reintento).
      final d = await LocalDb.instance.db;
      await d.update(
          'ops_queue',
          {'estado': 'pendiente', 'proximo_reintento': null},
          where: 'op_uuid = ?',
          whereArgs: ['y3-op']);
      final r2 = await SyncEngine.instance
          .sincronizarScopeDetallado('clientes');
      expect(r2.parcial, isFalse);
      expect(await _estadoDe('y3-op'), 'aplicada');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('Y-5 · idempotencia del re-POST contra el doble', () {
    test(
        'la misma op empujada dos veces aplica UNA vez '
        '(POST directo repetido + confirmación en lote)',
        () async {
      await _bdFresca();
      doble.opsRecibidas.clear();
      doble.aplicaciones.clear();
      doble.postsPorUuid.clear();
      await LocalDb.instance.queueOp(
        opUuid: 'y5-op',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 7, 'monto': 2000, 'metodo': 'efectivo'},
      );
      final r = await SyncEngine.instance.run();
      expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      expect(await _estadoDe('y5-op'), 'aplicada');
      expect(doble.aplicaciones['y5-op'], 1);
      final postsTrasCorrida = doble.postsPorUuid['y5-op'] ?? 0;
      expect(postsTrasCorrida, greaterThanOrEqualTo(1));

      // Re-POST literal de la MISMA fila (el reenvío que la
      // degradación de ASYNC-01 hace seguro): el doble la
      // recibe otra vez y NO la aplica dos veces.
      final fila = doble.opsRecibidas['y5-op']!;
      final cliente = HttpClient();
      try {
        for (var i = 0; i < 2; i++) {
          final req = await cliente.post(
              '127.0.0.1', doble.puerto, '/rest/v1/sync_ops');
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode([fila]));
          final res = await req.close();
          expect(res.statusCode, 201);
          await res.drain<void>();
        }
      } finally {
        cliente.close(force: true);
      }
      expect(doble.postsPorUuid['y5-op'], postsTrasCorrida + 2,
          reason: 'los re-POST llegaron (no es un vacío)');
      expect(doble.aplicaciones['y5-op'], 1,
          reason: 'una sola aplicación efectiva por op_uuid');
      expect(await _estadoDe('y5-op'), 'aplicada');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('Y-4 · dictamen en uso real', () {
    test(
        'ASYNC-07: dos disparos de ciclo concurrentes no '
        'duplican la aplicación de una op (duplicado '
        'benigno serializado por el candado)', () async {
      await _bdFresca();
      doble.opsRecibidas.clear();
      doble.aplicaciones.clear();
      doble.postsPorUuid.clear();
      await LocalDb.instance.queueOp(
        opUuid: 'y4-07-op',
        tipo: 'pago_mensual',
        payload: {'cliente_id': 7, 'monto': 2000, 'metodo': 'efectivo'},
      );
      final resultados = await Future.wait([
        SyncEngine.instance.run(),
        SyncEngine.instance.run(),
      ]);
      expect(resultados.any((r) => r.corrio), isTrue);
      expect(await _estadoDe('y4-07-op'), 'aplicada');
      expect(doble.aplicaciones['y4-07-op'], 1,
          reason: 'aunque corran dos disparos, la op se '
              'aplica una vez: el duplicado es benigno');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'ASYNC-09: la edición optimista NO-dinero regresa '
        'en la ventana del pull, pero la op viva conserva '
        'el dato y al confirmarse el espejo converge '
        '(sin pérdida)', () async {
      await _bdFresca();
      doble.filas.clear();
      doble.opsRecibidas.clear();
      doble.aplicaciones.clear();
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 7, {
        'id': 7,
        'nombre': 'Nombre Viejo',
        'estado': 'activo',
        'pagado_hasta': '2026-12-01',
      }, 1);
      // Edición optimista en curso (como la hace la ficha):
      // espejo local nuevo + op viva con el payload íntegro.
      await db.updateMirrorBasico(7, {'nombre': 'Nombre Nuevo'});
      await db.queueOp(
        opUuid: 'y4-09-op',
        tipo: 'editar_cliente',
        payload: {'cliente_id': 7, 'nombre': 'Nombre Nuevo'},
      );
      var espejo = await db.allMirror('clientes');
      expect(
          espejo.singleWhere((c) => c['id'] == 7)['nombre'],
          'Nombre Nuevo');

      // El servidor aún publica la fila VIEJA (la op no se
      // ha confirmado): el pull la pisa — la regresión
      // visual transitoria que describe ASYNC-09.
      doble.seq = 101;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 101,
          'data': {
            'id': 7,
            'nombre': 'Nombre Viejo',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
          },
        },
      ];
      await SyncEngine.instance.pull();
      espejo = await db.allMirror('clientes');
      expect(espejo.singleWhere((c) => c['id'] == 7)['nombre'],
          'Nombre Viejo',
          reason: 'ventana transitoria confirmada en uso: '
              'el campo no-dinero regresa hasta confirmar');
      // …pero el dato NO se pierde: vive en la op.
      final ops = await db.pendingOps();
      final op = ops.singleWhere((o) => o['op_uuid'] == 'y4-09-op');
      final payload = jsonDecode(op['payload'] as String)
          as Map<String, dynamic>;
      expect(payload['nombre'], 'Nombre Nuevo');

      // Confirmada la op, el servidor publica la fila nueva
      // y el espejo converge sin intervención.
      doble.seq = 102;
      doble.filas['sync_clientes'] = [
        {
          'id': 7,
          'sync_seq': 102,
          'data': {
            'id': 7,
            'nombre': 'Nombre Nuevo',
            'estado': 'activo',
            'pagado_hasta': '2026-12-01',
          },
        },
      ];
      final r = await SyncEngine.instance.run();
      expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
      expect(await _estadoDe('y4-09-op'), 'aplicada');
      espejo = await db.allMirror('clientes');
      expect(espejo.singleWhere((c) => c['id'] == 7)['nombre'],
          'Nombre Nuevo',
          reason: 'convergencia final: la regresión era '
              'solo la ventana, sin pérdida de datos');
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
        'ASYNC-08: un pull que queda por detrás del '
        'server_seq nuevo converge en el pull siguiente '
        '(ventana auto-curada, sin intervención)', () async {
      await _bdFresca();
      doble.filas.clear();
      final db = LocalDb.instance;
      doble.seq = 201;
      doble.filas['sync_clientes'] = [
        {
          'id': 701,
          'sync_seq': 201,
          'data': {
            'id': 701,
            'nombre': 'Testigo 201',
            'estado': 'activo',
            'pagado_hasta': '2027-01-01',
          },
        },
      ];
      await SyncEngine.instance.pull();
      expect(await db.getWatermarkTabla('clientes'), 201);
      // Entra un cambio DESPUÉS de ese pull (la ventana de
      // ASYNC-08: el pull anterior no lo pudo ver).
      doble.seq = 202;
      doble.filas['sync_clientes'] = [
        {
          'id': 702,
          'sync_seq': 202,
          'data': {
            'id': 702,
            'nombre': 'Testigo 202',
            'estado': 'activo',
            'pagado_hasta': '2027-01-01',
          },
        },
      ];
      // El pull siguiente (el temporizador de 2 min en el
      // teléfono real) lo cura solo.
      await SyncEngine.instance.pull();
      expect(await db.getWatermarkTabla('clientes'), 202);
      final espejo = await db.allMirror('clientes');
      expect(
          espejo.any((c) => c['id'] == 702), isTrue,
          reason: 'la fila de la ventana bajó en el ciclo '
              'siguiente sin tocar nada');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  group('Y-2 · ASYNC-02 en uso (cáscara montada)', () {
    testWidgets(
        'con Home montada en idle, las emisiones del motor '
        'no se auto-sostienen: la ventana queda acotada',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      final emisiones = <SyncStatus>[];
      final sub =
          SyncEngine.instance.statusStream.listen(emisiones.add);
      addTearDown(sub.cancel);
      await jornadaMontarHome(tester);
      // Ventana 1 tras el asentamiento del montaje.
      final c0 = emisiones.length;
      await jornadaDrenar(tester, vueltas: 10, ms: 150);
      final c1 = emisiones.length;
      // Ventana 2: si el lazo viviera, cada carga de Home
      // produciría una re-emisión que produciría otra
      // carga: el conteo crecería sin cota en AMBAS
      // ventanas a la velocidad de la E/S.
      await jornadaDrenar(tester, vueltas: 10, ms: 150);
      final c2 = emisiones.length;
      expect(c1 - c0, lessThanOrEqualTo(3),
          reason: 'ventana 1: ${c1 - c0} emisiones tras el '
              'montaje (el lazo daría decenas)');
      expect(c2 - c1, lessThanOrEqualTo(2),
          reason: 'ventana 2: ${c2 - c1} emisiones; el lazo '
              'Home↔motor no reaparece en uso');
      await jornadaCerrarCascara(tester);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
