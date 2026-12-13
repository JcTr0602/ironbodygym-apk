// Gestión 1.50 · Oleada 6-A10F · subcarril 6-3 (posiciones 79-117).
// Tests dirigidos por pieza; cada grupo cita su ficha.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ironbody_gym/localdb.dart';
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
}
