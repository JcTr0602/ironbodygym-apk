/// Carril corr139-g15 — correcciones G15 (pantallas de
/// sync/cola) de la oleada Gestión 1.39:
/// Nº22 G15-01, Nº23 G15-12, Nº32 G15-07, Nº65 G15-04,
/// Nº100 G15-02, Nº101 G15-11. (Nº103 es referencia.)
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/salud_sync.dart';
import 'package:ironbody_gym/ui/centro_sync.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/salud_sync_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

SaludSyncDatos _datos({
  List<EstadoTablaSalud> tablas = const [],
  int divergentes = 0,
  bool manifiestoSinLeer = false,
}) =>
    SaludSyncDatos(
      tablas: tablas,
      chequeoEn: null,
      completaEn: null,
      divergentes: divergentes,
      sinVerificar: const [],
      copiaUltima: null,
      copiaError: '',
      telefonos: const [],
      pendientes: 0,
      fallidas: 0,
      trabajoFueraCola: 0,
      manifiestoSinLeer: manifiestoSinLeer,
    );

EstadoTablaSalud _tabla(SemaforoTabla e) => EstadoTablaSalud(
      tablaLocal: 'clientes',
      nombre: 'Clientes',
      filas: 10,
      corruptas: 0,
      watermark: 5,
      estado: e,
      nota: '',
    );

void main() {
  group('Nº22 G15-01 — dinero en la Cola', () {
    test('un no-dueño no puede cancelar ops de dinero', () {
      for (final t in [
        'pago_mensual',
        'pago_diario',
        'gasto',
        'venta_suplemento',
        'anular_pago',
        'liquidar_entrega_efectivo',
      ]) {
        expect(esOpDineroCola(t), isTrue, reason: t);
        expect(puedeCancelarOpCola(esDueno: false, tipo: t), isFalse,
            reason: t);
        expect(puedeCancelarOpCola(esDueno: true, tipo: t), isTrue,
            reason: t);
      }
    });

    test('un no-dueño sí sigue pudiendo cancelar lo que no es dinero',
        () {
      expect(esOpDineroCola('editar_cliente'), isFalse);
      expect(
          puedeCancelarOpCola(esDueno: false, tipo: 'editar_cliente'),
          isTrue);
    });

    test('el registro de descartes viaja por la meta (ida y vuelta)',
        () {
      final lista = [
        {
          'uuid': 'u1',
          'tipo': 'pago_mensual',
          'etiqueta': 'Pago mensual',
          'nota': 'duplicada en papel',
          'fecha': '2026-11-24T09:00:00-05:00',
        }
      ];
      final vuelta = descartesDineroDesdeMeta(descartesDineroAMeta(lista));
      expect(vuelta, hasLength(1));
      expect(vuelta.single['nota'], 'duplicada en papel');
      expect(descartesDineroDesdeMeta(null), isEmpty);
      expect(descartesDineroDesdeMeta('no-json'), isEmpty);
      expect(descartesDineroDesdeMeta('{"x":1}'), isEmpty);
    });
  });

  group('Nº23 G15-12 — Cancelar durante la resolución', () {
    test('el botón Cancelar del diálogo se desactiva con _resolviendo',
        () {
      final src = File('lib/ui/diferencias_caja.dart').readAsStringSync();
      final i = src.indexOf("child: const Text('Cancelar')");
      expect(i, greaterThan(0));
      final antes = src.substring(i - 400, i);
      expect(antes, contains('_resolviendo'));
      expect(antes, contains('? null'));
    });
  });

  group('Nº32 G15-07 — puertas por rol', () {
    test('el dueño ve Salud y Taller; el entrenador no', () {
      expect(puertasHerramientasSync(esDueno: true),
          ['Salud', 'Taller del espejo', 'Bajada completa', 'Cola']);
      expect(puertasHerramientasSync(esDueno: false),
          ['Bajada completa', 'Cola']);
    });
  });

  group('Nº65 G15-04 — Sin verificar en la Cola', () {
    test('una lectura fallida basta; sin fallos no se marca', () {
      expect(
          colaLecturaSinVerificar(
              lecturasFallidas: 1, filtroProtegidosFallo: false),
          isTrue);
      expect(
          colaLecturaSinVerificar(
              lecturasFallidas: 0, filtroProtegidosFallo: true),
          isTrue);
      expect(
          colaLecturaSinVerificar(
              lecturasFallidas: 0, filtroProtegidosFallo: false),
          isFalse);
    });
  });

  group('Nº100 G15-02 — Salud no proclama «Todo subió»', () {
    test('con divergentes es fallo, no todoSubio', () {
      expect(
          estadoSaludSync(
              pendientes: 0,
              fallidas: 0,
              hayTablasEnRojo: false,
              divergentes: 2),
          EstadoSaludSync.fallo);
      expect(avisoSaludSyncDe(_datos(divergentes: 2)).texto,
          contains('no coinciden'));
    });

    test('con tabla atrasada (ámbar) es atrasado, no todoSubio', () {
      expect(
          estadoSaludSync(
              pendientes: 0,
              fallidas: 0,
              hayTablasEnRojo: false,
              hayTablasAtrasadas: true),
          EstadoSaludSync.atrasado);
      final aviso = avisoSaludSyncDe(_datos(tablas: [_tabla(SemaforoTabla.ambar)]));
      expect(aviso.texto, contains('atrasadas'));
      expect(aviso.texto, isNot(contains('Todo subió')));
    });

    test('con tabla sin leer o manifiesto sin leer es sinVerificar',
        () {
      expect(
          estadoSaludSync(
              pendientes: 0,
              fallidas: 0,
              hayTablasEnRojo: false,
              hayTablasSinLeer: true),
          EstadoSaludSync.sinVerificar);
      expect(
          estadoSaludSync(
              pendientes: 0,
              fallidas: 0,
              hayTablasEnRojo: false,
              manifiestoSinLeer: true),
          EstadoSaludSync.sinVerificar);
      // Con el manifiesto sin leer, su conteo no manda:
      // la pantalla pasa divergentes 0 y manda sinVerificar.
      expect(
          avisoSaludSyncDe(_datos(divergentes: 3, manifiestoSinLeer: true))
              .texto,
          contains('Sin verificar'));
    });

    test('limpio de verdad sigue siendo todoSubio', () {
      expect(
          estadoSaludSync(
              pendientes: 0, fallidas: 0, hayTablasEnRojo: false),
          EstadoSaludSync.todoSubio);
      expect(avisoSaludSyncDe(_datos()).texto, contains('Todo subió'));
    });
  });

  group('Nº101 G15-11 — reintento masivo de fotos', () {
    test('fuerza la QoS y cuenta fotos reales de la base', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      final dir = await getDatabasesPath();
      final dbPath = p.join(dir, 'ironbody.db');
      try {
        await File(dbPath).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      final db = await LocalDb.instance.db;
      // Una foto con 3 variantes + otra foto suelta.
      for (final tipo in ['thumb', 'display', 'original']) {
        await db.insert('fotos_cola', {
          'op_uuid': 'foto-a',
          'tipo': tipo,
          'ruta_local': '/tmp/a-$tipo.jpg',
          'estado': 'error',
          'intentos': 2,
          'ultimo_error': 'x',
          'creado_en': '2026-11-24T09:00:00.000-05:00',
          'actualizado_en': '2026-11-24T09:00:00.000-05:00',
        });
      }
      await db.insert('fotos_cola', {
        'op_uuid': 'foto-b',
        'tipo': 'display',
        'ruta_local': '/tmp/b.jpg',
        'estado': 'pendiente',
        'intentos': 1,
        'ultimo_error': 'x',
        'creado_en': '2026-11-24T09:00:00.000-05:00',
        'actualizado_en': '2026-11-24T09:00:00.000-05:00',
      });
      final n = await reintentarTodasFotosCola(db,
          esDueno: true, miTelegramId: null);
      expect(n, 2, reason: 'dos fotos, no cuatro filas');
      final filas = await db.query('fotos_cola');
      for (final f in filas) {
        expect(f['forzar_qos'], 1, reason: '${f['tipo']}');
        expect(f['estado'], 'pendiente');
        expect(f['intentos'], 0);
      }
    });
  });
}
