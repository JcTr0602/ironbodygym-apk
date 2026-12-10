/// Jornada 1.37 · carril D — YUNQUE CRUZADO local/doble
/// (GUIONES.md §«Yunque Cruzado», X-1…X-4).
///
/// Contra el doble en proceso del arnés de Y5 (ver
/// `jornada137_doble.dart` para su alcance exacto).
///
/// ALCANCE DECLARADO por pieza (qué pierna NO expone el
/// doble y por tanto NO se verifica aquí):
/// - El doble no ejecuta la lógica del servidor real: no
///   transforma una op en la fila publicada que la app de
///   Clientes descarga. Esa pierna (servidor Python /
///   Supabase → espejo de Clientes) queda para la
///   convergencia en vivo del banco Android.
/// - Lo que SÍ se verifica en cada X: la pierna de Gestión
///   completa contra el contrato — la op sale con el
///   payload íntegro y tipado, el doble la confirma, y la
///   fila publicada (sembrada en el doble tal como el
///   servidor la expone) baja al espejo con los campos y
///   tipos que el otro lado consume, sin renombres.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/congelaciones_gestion.dart';
import 'package:ironbody_gym/diario_sync.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'jornada137_doble.dart';

final doble = DobleJ137();
const _tidGabriel = 1403501391;
const _dueno = 735772141;

/// Espera a que el motor quede inactivo: los ciclos en
/// segundo plano que disparan registrarEntregaEfectivo /
/// procesarCola mueren contra la BD cerrada si un
/// resetParaTest les cierra el piso, y su error se
/// atribuye a otro test (la trampa documentada en
/// recogida_anulacion_test). La señal fiable NO es el
/// silencio del stream (un ciclo aparcado en un backoff
/// no emite y aun así tiene el candado): es la corrida
/// `en_curso` del Diario, que vive mientras el ciclo
/// corre. Se sondea hasta que desaparece (+ silencio de
/// 700 ms del stream como cierre). Se llama ANTES de
/// cada _bdFresca.
Future<void> _esperarSyncInactivo() async {
  for (var i = 0; i < 150; i++) {
    CorridaSync? enCurso;
    try {
      enCurso = await DiarioSync.instance.corridaEnCurso();
    } catch (_) {
      enCurso = null;
    }
    if (enCurso == null) {
      final done = Completer<void>();
      Timer? t;
      late StreamSubscription<SyncStatus> sub;
      void armar() {
        t?.cancel();
        t = Timer(const Duration(milliseconds: 700), () {
          if (!done.isCompleted) done.complete();
        });
      }

      sub = SyncEngine.instance.statusStream.listen((_) => armar());
      armar();
      await done.future;
      await sub.cancel();
      t?.cancel();
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

/// Drena la confirmación de [uuids] contra el doble: el
/// ciclo en segundo plano que disparan las mutaciones
/// (pushEnSegundoPlano de registrarEntregaEfectivo) puede
/// estar aparcado en un backoff SIN emitir y con el
/// candado tomado — la espera por silencio no lo ve y un
/// run() propio sale cortado por `enCurso`. Aquí se espera
/// al hecho (ops aplicadas), con run() de apoyo cuando el
/// candado queda libre.
Future<void> _confirmarContraDoble(List<String> uuids) async {
  for (var i = 0; i < 45; i++) {
    var todas = true;
    for (final u in uuids) {
      if (await _estadoDe(u) != 'aplicada') todas = false;
    }
    if (todas) return;
    final r = await SyncEngine.instance.run();
    if (!r.corrio) {
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }
  for (final u in uuids) {
    expect(await _estadoDe(u), 'aplicada',
        reason: 'la op $u se confirmó contra el doble');
  }
}

Future<void> _bdFresca() async {
  await LocalDb.resetParaTest();
  final db = LocalDb.instance;
  await db.db;
  await db.setMeta('ultimo_manifiesto', hoyHabanaIso());
}

Future<String?> _estadoDe(String uuid) async {
  final d = await LocalDb.instance.db;
  final rows = await d.query('ops_queue',
      columns: ['estado'], where: 'op_uuid = ?', whereArgs: [uuid]);
  return rows.isEmpty ? null : rows.first['estado'] as String?;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;

  setUpAll(() async {
    docs = await Directory.systemTemp.createTemp('j137x_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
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
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    await doble.cerrar();
    try {
      await docs.delete(recursive: true);
    } catch (_) {}
  });

  test(
      'X-1 · cobro → doble: la op sale íntegra y tipada; '
      'la fila publicada con el pagado_hasta nuevo baja '
      'al espejo con los campos que Clientes lee', () async {
    await _bdFresca();
    doble.filas.clear();
    doble.opsRecibidas.clear();
    doble.aplicaciones.clear();
    final db = LocalDb.instance;
    await db.upsertMirror('clientes', 7, {
      'id': 7,
      'nombre': 'Cliente Cruzado',
      'telefono': '58190007',
      'estado': 'activo',
      'cuenta_casa': 0,
      'pagado_hasta': '2026-12-16',
    }, 1);

    // El cobro real de Gestión: espejo optimista + op.
    await db.updateMirrorBasico(7, {'pagado_hasta': '2027-01-15'});
    await db.queueOp(
      opUuid: 'x1-pago',
      tipo: 'pago_mensual',
      payload: {
        'cliente_id': 7,
        'monto': 2000,
        'metodo': 'efectivo',
        'periodo': 'mensual',
        'pagado_hasta_anterior': '2026-12-16',
        'pagado_hasta_nuevo': '2027-01-15',
      },
    );

    final r = await SyncEngine.instance.run();
    expect(r.corrio, isTrue, reason: 'motivo=${r.motivoNoCorrio}');
    expect(await _estadoDe('x1-pago'), 'aplicada',
        reason: 'el doble confirmó el cobro en la corrida');

    // Pierna de subida: lo que el servidor recibió es el
    // contrato exacto, sin tipos rotos.
    final recibida = doble.opsRecibidas['x1-pago'];
    expect(recibida, isNotNull);
    expect(recibida!['tipo'], 'pago_mensual');
    final payload =
        (recibida['payload'] as Map).cast<String, dynamic>();
    expect(payload['cliente_id'], 7);
    expect(payload['cliente_id'], isA<int>());
    expect(payload['monto'], 2000);
    expect(payload['monto'], isA<num>());
    expect(payload['metodo'], 'efectivo');
    expect(payload['pagado_hasta_nuevo'], '2027-01-15');
    expect(payload['pagado_hasta_nuevo'], isA<String>());
    expect(payload['pagado_hasta_anterior'], '2026-12-16');

    // Pierna de bajada: la fila que el servidor publica
    // tras aplicar el cobro (sembrada en el doble tal como
    // PostgREST la expone: `data` como OBJETO jsonb) baja
    // al espejo y se lee con los tipos del contrato.
    doble.seq = 101;
    doble.filas['sync_clientes'] = [
      {
        'id': 7,
        'sync_seq': 101,
        'data': {
          'id': 7,
          'nombre': 'Cliente Cruzado',
          'telefono': '58190007',
          'estado': 'activo',
          'cuenta_casa': 0,
          'pagado_hasta': '2027-01-15',
        },
      },
    ];
    await SyncEngine.instance.pull();
    final espejo = await db.allMirror('clientes');
    final fila = espejo.singleWhere((c) => c['id'] == 7);
    expect(fila['pagado_hasta'], '2027-01-15',
        reason: 'el pagado_hasta nuevo es el que el otro '
            'lado consume');
    expect(fila['pagado_hasta'], isA<String>());
    expect(fila['nombre'], 'Cliente Cruzado');
    expect(fila['telefono'], '58190007');
    expect(fila['estado'], 'activo');
    expect(fila['cuenta_casa'], 0);
    expect(fila['cuenta_casa'], isA<int>(),
        reason: 'sin tipos rotos: cuenta_casa sigue entero');
    final leg = await db.conteoMirrorLegible('clientes');
    expect(leg.corruptas, 0);
    expect(leg.legibles, greaterThanOrEqualTo(1));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'X-2 · recogida y anulación ida y vuelta contra el '
      'doble: el pendiente baja con la recogida y la '
      'anulación lo restaura computando 0, sin doble conteo',
      () async {
    await _esperarSyncInactivo();
    await _bdFresca();
    doble.filas.clear();
    doble.opsRecibidas.clear();
    doble.aplicaciones.clear();
    final db = LocalDb.instance;
    final d = await db.db;
    // Pago en efectivo de Gabriel aún sin entregar (espejo).
    await d.insert('pagos', {
      'id': 501,
      'data': jsonEncode({
        'id': 501,
        'monto': 2000,
        'metodo': 'efectivo',
        'entregado': 0,
        'fecha': '2026-11-18',
        'telegram_user_id': _tidGabriel,
      }),
      'sync_seq': 501,
      'fecha': '2026-11-18',
      'cliente_id': 7,
      'telegram_user_id': _tidGabriel,
      'metodo': 'efectivo',
    });
    expect(await pendienteEntrega(_tidGabriel), 2000,
        reason: 'punto de partida: Gabriel debe 2000');

    // Recogida anticipada registrada por el dueño (H4):
    // libro local + op liquidar_entrega_efectivo.
    final uuidRecogida = await registrarEntregaEfectivo(
      entrenadorTelegramId: _tidGabriel,
      montoEntregado: 2000,
      autorDuenoId: _dueno,
      permitirAnticipada: true,
    );
    expect(await pendienteEntrega(_tidGabriel), 0,
        reason: 'la recogida descuenta en el acto');
    expect(await contribucionLibroC1(_tidGabriel), 2000);

    // Ida: ambas ops viajan al doble y se confirman.
    final uuidAnulacion = await anularEntregaEfectivo(
      entregaOpUuid: uuidRecogida,
      entrenadorTelegramId: _tidGabriel,
      montoEntregado: 2000,
      autorDuenoId: _dueno,
    );
    expect(await contribucionLibroC1(_tidGabriel), 0,
        reason: 'la anulación deja de descontar en el acto');
    expect(await pendienteEntrega(_tidGabriel), 2000,
        reason: 'el pendiente se restaura entero en local');

    await _confirmarContraDoble([uuidRecogida, uuidAnulacion]);
    expect(doble.opsRecibidas.containsKey(uuidRecogida), isTrue,
        reason: 'la recogida llegó al servidor (doble)');
    expect(doble.opsRecibidas.containsKey(uuidAnulacion), isTrue,
        reason: 'la anulación llegó al servidor (doble)');
    expect(doble.aplicaciones[uuidRecogida], 1);
    expect(doble.aplicaciones[uuidAnulacion], 1);
    final pAnul = (doble.opsRecibidas[uuidAnulacion]!['payload']
            as Map)
        .cast<String, dynamic>();
    expect(pAnul['entrega_op_uuid'], uuidRecogida,
        reason: 'la anulación referencia a SU recogida');

    // Vuelta: el espejo publicado trae la recogida YA
    // anulada en el servidor (fila con la forma anulada);
    // ningún lector la vuelve a contar.
    doble.seq = 101;
    doble.filas['sync_entregas_efectivo'] = [
      {
        'id': 9901,
        'sync_seq': 101,
        'data': {
          'id': 9901,
          'op_uuid': uuidRecogida,
          'entrenador_telegram_id': _tidGabriel,
          'monto_entregado': 2000,
          'fecha_habana': '2026-11-20',
          'autor_dueno_id': _dueno,
          'movimiento': 'entrega_efectivo_dueno',
          'creada_ts': '2026-11-20T09:00:00',
          'op_ids_json': '{"pagos":[],"pagos_diarios":[],'
              '"ventas_suplementos":[],"servicio_ventas":[]}',
          'resto_sin_ids': 0,
        },
      },
    ];
    await SyncEngine.instance.pull();
    expect(await contribucionLibroC1(_tidGabriel), 0,
        reason: 'computando la vuelta: la recogida anulada '
            'aporta 0 también desde el espejo');
    expect(await pendienteEntrega(_tidGabriel), 2000,
        reason: 'sin doble conteo en ningún sentido: el '
            'pago sigue debiéndose entero, una sola vez');
    final hist = await historialEntregasC1(_tidGabriel);
    expect(hist.where((e) => '${e['op_uuid']}' == uuidRecogida),
        hasLength(1),
        reason: 'una sola fila fusionada por op_uuid '
            '(libro local + espejo no duplican)');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'X-3 · congelación: la fila que baja por '
      'sync_cliente_congelaciones deja al cliente PAUSADO '
      'en los lectores (no vencido)', () async {
    await _esperarSyncInactivo();
    await _bdFresca();
    doble.filas.clear();
    final db = LocalDb.instance;
    // Cliente vencido en el espejo (pagado_hasta pasado).
    await db.upsertMirror('clientes', 8, {
      'id': 8,
      'nombre': 'Cliente Pausado',
      'estado': 'activo',
      'pagado_hasta': '2026-11-01',
    }, 1);
    final hoy = ahoraHabana();
    final fila8 = (await db.allMirror('clientes'))
        .singleWhere((c) => c['id'] == 8);
    final dias8 = diasRestantes('${fila8['pagado_hasta']}');
    expect(dias8, isNotNull);
    expect(dias8!, lessThan(0),
        reason: 'el pagado_hasta sembrado ya venció');
    expect(
        clienteVencidoCobrable(
            esCasa: false, pausado: false, dias: dias8),
        isTrue,
        reason: 'sin pausa, el cliente SÍ está vencido: '
            'el contraste es real');

    // La congelación aprobada y EN CURSO baja por su tabla.
    final desde = hoy.subtract(const Duration(days: 2));
    final hasta = hoy.add(const Duration(days: 5));
    String f(DateTime x) =>
        '${x.year.toString().padLeft(4, '0')}-'
        '${x.month.toString().padLeft(2, '0')}-'
        '${x.day.toString().padLeft(2, '0')}';
    doble.seq = 101;
    doble.filas['sync_cliente_congelaciones'] = [
      {
        'id': 'cong-x3-1',
        'sync_seq': 101,
        'data': {
          'id': 'cong-x3-1',
          'cliente_id': 8,
          'motivo_categoria': 'viaje',
          'motivo': 'Viaje de trabajo',
          'estado': 'aprobada',
          'desde': f(desde),
          'hasta': f(hasta),
          'inicio_efectivo': f(desde),
          'hasta_efectivo': f(hasta),
        },
      },
    ];
    final rPull = await SyncEngine.instance.pull();
    expect(rPull.corrio, isTrue,
        reason: 'el pull corrió (motivo=${rPull.motivoNoCorrio})');

    final espejo =
        await db.allMirror('cliente_congelaciones');
    expect(espejo, hasLength(1),
        reason: 'la congelación bajó al espejo local');
    final cong = CongelacionGestion.fromJson(espejo.single);
    expect(cong.clienteId, 8);
    expect(cong.esAprobada, isTrue);
    expect(cong.enCursoEn(hoy), isTrue,
        reason: 'la marca de pausa se consume tal cual: '
            'aprobada y en curso hoy');
    final ids = await CongelacionesService.instance
        .idsCongeladosEnCurso(hoy).then((r) => r.datos);
    expect(ids, contains(8));
    expect(
        clienteVencidoCobrable(
            esCasa: false,
            pausado: ids.contains(8),
            dias: dias8),
        isFalse,
        reason: 'con la pausa consumida, el lector lo ve '
            'pausado, NO vencido');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test(
      'X-4 · foto de inscripción (SP-01 cruzado): no se '
      'publica hasta que el servidor confirma al cliente; '
      'tras bajar el espejo, la foto se vincula y su op '
      'viaja al doble', () async {
    await _esperarSyncInactivo();
    await _bdFresca();
    doble.filas.clear();
    doble.opsRecibidas.clear();
    doble.aplicaciones.clear();
    final db = LocalDb.instance;
    final d = await db.db;

    // Foto display de la inscripción del cliente 240, con
    // los bytes ya en Storage (storage_path persistido),
    // pero el cliente AÚN no está en el espejo: el servidor
    // no ha confirmado/publicado la inscripción.
    final archivo = File(p.join(docs.path, 'op-insc-x4-display.webp'));
    await archivo.writeAsBytes(List.filled(1024, 7));
    final creadoEn = isoHabana(ahoraHabana());
    await d.insert('fotos_cola', {
      'op_uuid': 'op-insc-x4',
      'tipo': 'display',
      'cliente_id': 240,
      'ruta_local': archivo.path,
      'estado': 'pendiente',
      'intentos': 0,
      'creado_en': creadoEn,
      'actualizado_en': creadoEn,
      'storage_path': 'clientes/240/op-insc-x4_display.webp',
    });

    final n1 = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n1, 0, reason: 'sin espejo no hay publicación');
    var filas = await d.query('fotos_cola',
        where: 'op_uuid = ? AND tipo = ?',
        whereArgs: ['op-insc-x4', 'display']);
    expect(filas.single['estado'], 'pendiente',
        reason: 'NO completada sin vincular: la foto no '
            'se da por publicada');
    expect(filas.single['intentos'], 0,
        reason: 'esperar la confirmación no quema intentos');
    expect(
        await d.query('ops_queue',
            where: 'tipo = ?', whereArgs: ['foto']),
        isEmpty,
        reason: 'ninguna op foto nace antes de la '
            'confirmación: nada se publica al otro lado');

    // El servidor confirma: el cliente baja por el pull
    // contra el doble.
    doble.seq = 101;
    doble.filas['sync_clientes'] = [
      {
        'id': 240,
        'sync_seq': 101,
        'data': {
          'id': 240,
          'nombre': 'Clienta Foto X4',
          'estado': 'activo',
          'pagado_hasta': '2027-01-15',
        },
      },
    ];
    final rPull = await SyncEngine.instance.pull();
    expect(rPull.corrio, isTrue,
        reason: 'el pull corrió (motivo=${rPull.motivoNoCorrio})');
    await d.update('fotos_cola', {'proximo_intento_en': null},
        where: 'op_uuid = ?', whereArgs: ['op-insc-x4']);

    final n2 = await FotosColaService.instance
        .procesarCola()
        .timeout(const Duration(seconds: 60));
    expect(n2, 1, reason: 'con el espejo presente, vincula');
    filas = await d.query('fotos_cola',
        where: 'op_uuid = ? AND tipo = ?',
        whereArgs: ['op-insc-x4', 'display']);
    expect(filas.single['estado'], 'completada',
        reason: 'completada CON vinculación, no antes');

    final opsFoto = await d.query('ops_queue',
        where: 'tipo = ?', whereArgs: ['foto']);
    expect(opsFoto, hasLength(1));
    final esperado = const Uuid().v5(
        '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
        'foto:op-insc-x4:display');
    expect(opsFoto.single['op_uuid'], esperado);
    final espejo240 = await db.allMirror('clientes');
    final fila240 =
        espejo240.singleWhere((c) => c['id'] == 240);
    expect(fila240['foto_storage'],
        'clientes/240/op-insc-x4_display.webp');
    expect(fila240['foto_uuid'], 'op-insc-x4');

    // Y la op foto viaja al doble y se confirma: el enlace
    // queda en manos del servidor con su payload íntegro.
    await _confirmarContraDoble([esperado]);
    final recibida = doble.opsRecibidas[esperado];
    expect(recibida, isNotNull,
        reason: 'el doble recibió la op foto tras la '
            'confirmación, nunca antes');
    final payload =
        (recibida!['payload'] as Map).cast<String, dynamic>();
    expect(payload['cliente_id'], 240);
    expect(payload['storage_path'],
        'clientes/240/op-insc-x4_display.webp');
    expect(payload['foto_uuid'], 'op-insc-x4');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
