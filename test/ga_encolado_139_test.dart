/// 1.39 · Familia G-A «encolado ≠ hecho» (caza G-A-26/27/44/47):
/// la UI no anuncia como hecho lo que solo está encolado.
///
/// - G-A-26: `estadoLiquidacionNomina` distingue la liquidación
///   CONFIRMADA (espejo u op aplicada) de la que solo sostiene
///   una op en cola de este teléfono (pendienteSync), que es lo
///   que `nominaLiquidada` ya daba por «liquidada».
/// - G-A-44: una incidencia con su decisión (aprobar/descartar)
///   aún en cola sale de `incidenciasSyncPendientes`.
/// - G-A-26/27/44/47 (rótulos): contratos de texto sobre las
///   pantallas — el chip/diálogo de Nómina, los snacks de
///   Solicitudes e Incidencias y el diálogo de eliminar usuario
///   llevan la marca de sincronización pendiente.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

Future<void> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _encolarLiquidacion({String estado = 'pendiente'}) async {
  final uuid = const Uuid().v4();
  await LocalDb.instance.queueOp(
    opUuid: uuid,
    tipo: 'liquidar_nomina',
    payload: {
      'mes': '2026-10',
      'entrenador': 'uuid-gabriel',
      'entrenador_telegram_id': 1403501391,
    },
  );
  if (estado != 'pendiente') {
    final d = await LocalDb.instance.db;
    await d.update('ops_queue', {'estado': estado},
        where: 'op_uuid = ?', whereArgs: [uuid]);
  }
}

void main() {
  group('G-A-26 · clasificarLiquidacionNomina (puro)', () {
    test('espejo manda: confirmada aunque no haya ops', () {
      expect(
          AdelantosService.clasificarLiquidacionNomina(
              enEspejo: true, estadosOps: const []),
          EstadoLiquidacionNomina.confirmada);
    });
    test('op aplicada: confirmada', () {
      expect(
          AdelantosService.clasificarLiquidacionNomina(
              enEspejo: false, estadosOps: const ['aplicada']),
          EstadoLiquidacionNomina.confirmada);
      // Aplicada gana aunque conviva con otra en cola.
      expect(
          AdelantosService.clasificarLiquidacionNomina(
              enEspejo: false,
              estadosOps: const ['pendiente', 'aplicada']),
          EstadoLiquidacionNomina.confirmada);
    });
    test('solo en cola (pendiente/enviada/error): pendienteSync', () {
      for (final e in ['pendiente', 'enviada', 'error']) {
        expect(
            AdelantosService.clasificarLiquidacionNomina(
                enEspejo: false, estadosOps: [e]),
            EstadoLiquidacionNomina.pendienteSync,
            reason: e);
      }
    });
    test('sin respaldo o solo rechazada: noLiquidada', () {
      expect(
          AdelantosService.clasificarLiquidacionNomina(
              enEspejo: false, estadosOps: const []),
          EstadoLiquidacionNomina.noLiquidada);
      expect(
          AdelantosService.clasificarLiquidacionNomina(
              enEspejo: false, estadosOps: const ['rechazada']),
          EstadoLiquidacionNomina.noLiquidada);
    });
  });

  group('G-A-26 · estadoLiquidacionNomina (BD)', () {
    test('op liquidar_nomina pendiente: nominaLiquidada SÍ pero '
        'estado = pendienteSync', () async {
      await _preparar();
      await _encolarLiquidacion();
      final s = AdelantosService.instance;
      // El mecanismo que la UI confundía con «pagada»:
      expect(await s.nominaLiquidada('2026-10', 'uuid-gabriel'), isTrue);
      expect(await s.estadoLiquidacionNomina('2026-10', 'uuid-gabriel'),
          EstadoLiquidacionNomina.pendienteSync);
      // Coincidencia por telegram_id, como nominaLiquidada.
      expect(await s.estadoLiquidacionNomina('2026-10', '1403501391'),
          EstadoLiquidacionNomina.pendienteSync);
      // Otro entrenador / otro mes: nada.
      expect(await s.estadoLiquidacionNomina('2026-10', 'uuid-duany'),
          EstadoLiquidacionNomina.noLiquidada);
      expect(await s.estadoLiquidacionNomina('2026-09', 'uuid-gabriel'),
          EstadoLiquidacionNomina.noLiquidada);
    });

    test('op aplicada (servidor aceptó, espejo aún no): confirmada',
        () async {
      await _preparar();
      await _encolarLiquidacion(estado: 'aplicada');
      expect(
          await AdelantosService.instance
              .estadoLiquidacionNomina('2026-10', 'uuid-gabriel'),
          EstadoLiquidacionNomina.confirmada);
    });

    test('fila en el espejo nomina_liquidada: confirmada', () async {
      await _preparar();
      final d = await LocalDb.instance.db;
      await d.insert('nomina_liquidada', {
        'id': '2026-10|uuid-gabriel',
        'data': jsonEncode({
          'mes': '2026-10',
          'entrenador': 'uuid-gabriel',
          'entrenador_telegram_id': 1403501391,
        }),
        'sync_seq': 1,
      });
      expect(
          await AdelantosService.instance
              .estadoLiquidacionNomina('2026-10', 'uuid-gabriel'),
          EstadoLiquidacionNomina.confirmada);
    });
  });

  group('G-A-44 · decisión de incidencia en cola', () {
    Future<void> sembrarIncidencia(String id) async {
      await LocalDb.instance.upsertMirrorTexto('incidencias_sync', id, {
        'id': id,
        'tipo': 'pago_mensual',
        'estado': 'pendiente',
        'payload': null,
        'dispositivo': 'Teléfono de prueba',
        'creada_en': '2026-11-08T09:30:00',
      }, 1);
    }

    test('sin decisión encolada: la incidencia está en Pendientes',
        () async {
      await _preparar();
      await sembrarIncidencia('inc-1');
      final p = await incidenciasSyncPendientes();
      expect(p.map((e) => '${e['id']}'), contains('inc-1'));
      expect(await incidenciasSyncConDecisionEnCola(), isEmpty);
    });

    test('con la op de descarte en cola: fuera de Pendientes y '
        'marcada como decisión en cola', () async {
      await _preparar();
      await sembrarIncidencia('inc-1');
      await sembrarIncidencia('inc-2');
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'descartar_incidencia_sync',
        payload: {'incidencia_id': 'inc-1'},
      );
      expect(await incidenciasSyncConDecisionEnCola(), {'inc-1'});
      final p = await incidenciasSyncPendientes();
      expect(p.map((e) => '${e['id']}'), ['inc-2']);
    });

    test('con la op de aprobación en cola: también fuera', () async {
      await _preparar();
      await sembrarIncidencia('inc-1');
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'aprobar_incidencia_sync',
        payload: {'incidencia_id': 'inc-1'},
      );
      final p = await incidenciasSyncPendientes();
      expect(p, isEmpty);
    });

    test('si la op sale de la cola sin aplicarse (rechazada), la '
        'incidencia reaparece en Pendientes', () async {
      await _preparar();
      await sembrarIncidencia('inc-1');
      final uuid = const Uuid().v4();
      await LocalDb.instance.queueOp(
        opUuid: uuid,
        tipo: 'descartar_incidencia_sync',
        payload: {'incidencia_id': 'inc-1'},
      );
      final d = await LocalDb.instance.db;
      await d.update('ops_queue', {'estado': 'rechazada'},
          where: 'op_uuid = ?', whereArgs: [uuid]);
      final p = await incidenciasSyncPendientes();
      expect(p.map((e) => '${e['id']}'), contains('inc-1'));
    });
  });

  group('Rótulos honestos (contrato de texto)', () {
    String leer(String ruta) => File(ruta).readAsStringSync();

    test('G-A-26 · nomina.dart rotula el estado encolado', () {
      final s = leer('lib/ui/nomina.dart');
      expect(s, contains('Marcada como pagada · se sincronizará'));
      expect(s, contains('estadoLiquidacionNomina'));
      // El título «hecho» solo vive en la rama confirmada.
      expect(s, contains("? 'Marcada como pagada · se sincronizará'"));
      expect(s, contains(": 'Nómina pagada ✓'"));
    });

    test('G-A-27 · solicitudes_adelanto.dart lleva «(se sincronizará)»',
        () {
      final s = leer('lib/ui/solicitudes_adelanto.dart');
      expect(s, contains('(se sincronizará)'));
      expect(s, contains('Solicitud rechazada (se sincronizará).'));
      expect(s, isNot(contains("_snack('Solicitud rechazada.');")));
    });

    test('G-A-44 · incidencias_sync.dart: descarte simétrico', () {
      final s = leer('lib/ui/incidencias_sync.dart');
      expect(s, contains('Descartada. Se aplicará al sincronizar.'));
      expect(s, contains('Aprobación enviada. Se aplicará al sincronizar.'));
      expect(s, isNot(contains("'Incidencia descartada.'")));
    });

    test('G-A-47 · usuarios.dart: sin «inmediatamente»', () {
      final s = leer('lib/ui/usuarios.dart');
      expect(s,
          contains('Perderá acceso en cuanto la orden se sincronice'));
      expect(s, isNot(contains('Perderá acceso inmediatamente')));
    });
  });
}
