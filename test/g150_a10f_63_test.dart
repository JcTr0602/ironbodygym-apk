// Gestión 1.50 · Oleada 6-A10F · subcarril 6-3 (posiciones 79-117).
// Tests dirigidos por pieza; cada grupo cita su ficha.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/exportar_excel.dart';
import 'package:ironbody_gym/ui/listas.dart';

Future<Database> _dbFotos() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

Future<void> _filaFoto(Database db, String uuid, String tipo,
    {String estado = 'error', int? telegramId}) async {
  await db.insert('fotos_cola', {
    'op_uuid': uuid,
    'tipo': tipo,
    'ruta_local': '/tmp/$uuid-$tipo.jpg',
    'estado': estado,
    'intentos': 2,
    'ultimo_error': 'x',
    if (telegramId != null) 'telegram_id': telegramId,
    'creado_en': '2026-11-24T09:00:00.000-05:00',
    'actualizado_en': '2026-11-24T09:00:00.000-05:00',
  });
}

void main() {
  group('A10-22·e — reintento masivo: conteo y update atómicos', () {
    test('cuenta fotos distintas y marca exactamente esas filas', () async {
      final db = await _dbFotos();
      for (final tipo in ['thumb', 'display', 'original']) {
        await _filaFoto(db, 'foto-a', tipo);
      }
      await _filaFoto(db, 'foto-b', 'display', estado: 'pendiente');
      await _filaFoto(db, 'foto-c', 'display', estado: 'subiendo');
      final n =
          await reintentarTodasFotosCola(db, esDueno: true, miTelegramId: null);
      expect(n, 2, reason: 'foto-a y foto-b; foto-c está subiendo');
      final filas = await db.query('fotos_cola',
          where: "op_uuid IN ('foto-a','foto-b')");
      for (final f in filas) {
        expect(f['estado'], 'pendiente');
        expect(f['intentos'], 0);
        expect(f['forzar_qos'], 1);
      }
      final c = await db.query('fotos_cola', where: "op_uuid = 'foto-c'");
      expect(c.single['estado'], 'subiendo',
          reason: 'la fila fuera del where no se toca');
    });

    test('no-dueño sin identidad no marca nada (fail-closed)', () async {
      final db = await _dbFotos();
      await _filaFoto(db, 'foto-a', 'display');
      final n = await reintentarTodasFotosCola(db,
          esDueno: false, miTelegramId: null);
      expect(n, 0);
      final filas = await db.query('fotos_cola');
      expect(filas.single['estado'], 'error');
    });
  });

  group('A10-22·f — buscar por teléfono formateado encuentra', () {
    test('teléfono guardado con espacios y prefijo casa por dígitos', () {
      final c = <String, dynamic>{
        'nombre': 'Juan Pérez',
        'telefono': '+53 5123 4567',
        'movil': null,
        'carnet': '95010112345',
      };
      expect(coincideBusquedaListas(c, '51234567'), isTrue);
      expect(coincideBusquedaListas(c, '5123-4567'), isTrue);
      expect(coincideBusquedaListas(c, '+53 5123 4567'), isTrue);
      expect(coincideBusquedaListas(c, '59998877'), isFalse);
    });

    test('el carnet sigue encontrando y el nombre también', () {
      final c = <String, dynamic>{
        'nombre': 'Juan Pérez',
        'telefono': '51234567',
        'movil': null,
        'carnet': '95010112345',
      };
      expect(coincideBusquedaListas(c, '95010112345'), isTrue);
      expect(coincideBusquedaListas(c, 'perez juan'), isTrue);
    });
  });

  group('A10-22·o — directorio de exportación único y barrido', () {
    test('cada sello da un directorio distinto y el anterior se barre',
        () async {
      final tmp =
          await Directory.systemTemp.createTemp('a10f_o22_');
      addTearDown(() async {
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      });
      final d1 = await prepararDirExportacion(tmp, 111);
      await File('${d1.path}/clientes_ironbody.csv')
          .writeAsString('datos');
      final d2 = await prepararDirExportacion(tmp, 222);
      expect(d1.path, isNot(d2.path));
      expect(await d2.exists(), isTrue);
      expect(await d1.exists(), isFalse,
          reason: 'la exportación anterior se barre al preparar la nueva');
      // Un directorio ajeno no se toca.
      final ajeno = Directory('${tmp.path}/otra_cosa');
      await ajeno.create();
      await prepararDirExportacion(tmp, 333);
      expect(await ajeno.exists(), isTrue);
    });
  });

  group('A10-23·a — cargar() de permisos es single-flight', () {
    test('dos cargar() solapados comparten el mismo vuelo', () async {
      // Supabase inicializado contra un puerto muerto: la
      // RPC falla por red y cargar() cae a la caché (false),
      // que es lo que el vuelo compartido debe devolver.
      try {
        await Supabase.initialize(
            url: 'http://127.0.0.1:9', anonKey: 'test-anon');
      } catch (_) {}
      SharedPreferences.setMockInitialValues({});
      final p = PermisosEntrenador();
      p.limpiar();
      final f1 = p.cargar();
      final f2 = p.cargar();
      expect(identical(f1, f2), isTrue,
          reason: 'el segundo cargar() devuelve el vuelo en curso');
      // Sin Supabase en el test, la RPC falla y manda la
      // caché: false en ambos, sin excepción.
      expect(await f1, isFalse);
      expect(await f2, isFalse);
      // Terminado el vuelo, un nuevo cargar() abre otro.
      final f3 = p.cargar();
      expect(identical(f1, f3), isFalse);
      expect(await f3, isFalse);
    });
  });

  group('A10-24·e — cabecera del lote de Bajados en hora Habana', () {
    test('un sello UTC se imprime convertido, no crudo', () {
      // 16:35 UTC = 11:35 en La Habana (UTC-5 en diciembre).
      expect(cabeceraLoteBajados('2026-12-13T16:35:00Z'),
          'Lote de 11:35 del 13/12');
      expect(cabeceraLoteBajados(null), 'Lote sin fecha registrada');
      expect(cabeceraLoteBajados('no-es-fecha'),
          'Lote sin fecha registrada');
    });
  });

  group('A10-24·b — audiencia desconocida no se etiqueta «Todos»', () {
    AnuncioAdmin conAudiencia(String a) => AnuncioAdmin(
          id: 1,
          titulo: 'T',
          cuerpoMd: 'C',
          audiencia: a,
          clienteIds: const [],
          descartable: true,
          desde: null,
          hasta: null,
          activo: true,
          creadoEn: '2026-01-01T00:00:00Z',
          actualizadoEn: '2026-01-01T00:00:00Z',
        );
    test('las conocidas conservan su etiqueta', () {
      expect(conAudiencia('todos').audienciaTexto,
          'Todos (clientes e invitados)');
      expect(conAudiencia('clientes').audienciaTexto, 'Solo clientes');
      expect(conAudiencia('invitados').audienciaTexto, 'Solo invitados');
    });
    test('una audiencia no reconocida se dice sin especificar', () {
      expect(conAudiencia('socios').audienciaTexto,
          'Audiencia sin especificar');
      expect(conAudiencia('').audienciaTexto, 'Audiencia sin especificar');
    });
  });

  group('A10-24·o — MUERTA: el resumen ya usa una sola fuente de filas',
      () {
    test('totalFilas se calcula una vez y alimenta filas y texto', () {
      final fuente = File('lib/ui/exportar_excel.dart').readAsStringSync();
      expect(fuente.contains('final totalFilas = filasDe(csvClientes)'),
          isTrue);
      expect(fuente.contains('filas: totalFilas,'), isTrue);
      expect(
          'filasDe(csvClientes) +\n            filasDe(csvPagos)'
              .allMatches(fuente)
              .length,
          0,
          reason: 'la suma duplicada (campo y texto por separado) '
              'desapareció con la reescritura de A10-23·o');
    });
  });

  group('A10-24·m — MUERTA: las marcas locales ya se leen en lote', () {
    test('ocultosPorMarcasLocales es una lectura en lote y _cargar '
        'la invoca una sola vez', () {
      final fuente = File('lib/ui/panel_premios.dart').readAsStringSync();
      // La función reconcilia en lote (M5-B6): una lectura
      // de metas por prefijo y UNA consulta de estados.
      final cuerpo = fuente.substring(
          fuente.indexOf('Future<Set<int>> ocultosPorMarcasLocales'),
          fuente.indexOf('/// 1.28 (M5-B2)'));
      expect(cuerpo.contains('metasValoresConPrefijo'), isTrue);
      expect(cuerpo.contains('estadosOps(opUuids)'), isTrue);
      // _cargar la pasa una sola vez por carga; la
      // relectura en cada carga es la reconciliación
      // M5-A3 (un rechazo del servidor libera el vale),
      // no un await repetido por vale.
      final cargar = fuente.substring(
          fuente.indexOf('Future<void> _cargar() async'),
          fuente.indexOf('/// Aprobación real'));
      expect('ocultosPorMarcasLocales(bandeja)'.allMatches(cargar).length,
          1);
    });
  });

  group('A10-23·n — MUERTA: el cliente ya se resuelve una vez al cargar',
      () {
    test('clientePorId solo se llama en _cargar, no por operación', () {
      final fuente =
          File('lib/ui/panel_resto_sistema.dart').readAsStringSync();
      final llamadas = 'clientePorId('.allMatches(fuente).length;
      // Una sola llamada real (en _cargar, F5-22) + la del
      // import show.
      expect(llamadas, 1,
          reason: 'la resolución por-op ya no existe: _cargar '
              'precarga _nombresClientes y _contextoOp solo lee el mapa');
      expect(fuente.contains('_nombresClientes = nombres'), isTrue);
      final contexto = fuente.substring(
          fuente.indexOf('String _contextoOpSinCache'));
      expect(contexto.contains('clientePorId'), isFalse);
    });
  });

  group('A10-23·e — reintento por grupo sin casts frágiles', () {
    test('reintentarFotoGrupoCola marca las no completadas del grupo',
        () async {
      final db = await _dbFotos();
      await _filaFoto(db, 'foto-g', 'thumb');
      await _filaFoto(db, 'foto-g', 'display', estado: 'completada');
      await _filaFoto(db, 'foto-h', 'display');
      final n = await reintentarFotoGrupoCola(db, 'foto-g',
          esDueno: true, miTelegramId: null);
      expect(n, 1, reason: 'solo la variante en error del grupo');
      final filas = await db.query('fotos_cola',
          where: "op_uuid = 'foto-g'", orderBy: 'tipo');
      expect(filas.firstWhere((f) => f['tipo'] == 'thumb')['estado'],
          'pendiente');
      expect(filas.firstWhere((f) => f['tipo'] == 'display')['estado'],
          'completada');
    });
  });
}
