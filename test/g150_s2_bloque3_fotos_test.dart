// 1.50 · A2-16·C (comprobar-y-encolar atómico de adelantos/
// rellenos) y A2-21·C (fotos huérfanas descartables).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque2_resto.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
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

Future<int> _foto(Database db,
    {required String opUuid,
    required String estado,
    required String creadoEn}) async {
  return db.insert('fotos_cola', {
    'op_uuid': opUuid,
    'tipo': 'display',
    'cliente_id': 1,
    'ruta_local': '/tmp/x.jpg',
    'estado': estado,
    'intentos': 0,
    'creado_en': creadoEn,
    'actualizado_en': creadoEn,
  });
}

Future<void> _op(Database db,
    {required String uuid, required String estado}) async {
  await db.insert('ops_queue', {
    'op_uuid': uuid,
    'tipo': 'subir_foto',
    'payload': jsonEncode({}),
    'estado': estado,
    'creada_ts': creadoAhora(),
    'telegram_id': 111,
  });
}

String creadoAhora() => isoHabana(ahoraHabana());

void main() {
  group('A2-21·C · fotos huérfanas descartables', () {
    test('error+op rechazada sí; pendiente de op rechazada NO; '
        'pendiente sin op viva y vieja sí; pendiente reciente no',
        () async {
      final db = await _abrirDbVacia();
      final vieja =
          isoHabana(ahoraHabana().subtract(const Duration(days: 30)));
      await _op(db, uuid: 'op-rech', estado: 'rechazada');
      await _op(db, uuid: 'op-viva', estado: 'pendiente');
      final fError = await _foto(db,
          opUuid: 'op-rech', estado: 'error', creadoEn: vieja);
      final fPendRech = await _foto(db,
          opUuid: 'op-rech', estado: 'pendiente', creadoEn: vieja);
      final fPendVieja = await _foto(db,
          opUuid: 'op-fantasma', estado: 'pendiente', creadoEn: vieja);
      final fPendNueva = await _foto(db,
          opUuid: 'op-fantasma',
          estado: 'pendiente',
          creadoEn: creadoAhora());
      final fPendViva = await _foto(db,
          opUuid: 'op-viva', estado: 'pendiente', creadoEn: vieja);

      final lista = await fotosHuerfanasDescartables();
      final ids = {for (final f in lista) (f['id'] as num).toInt()};
      expect(ids, containsAll([fError, fPendVieja]));
      expect(ids, isNot(contains(fPendRech)),
          reason: 'una pendiente de op rechazada puede estar '
              'en subida: no descartable');
      expect(ids, isNot(contains(fPendNueva)));
      expect(ids, isNot(contains(fPendViva)));

      // El DELETE lleva el mismo predicado: la pendiente de
      // op rechazada no se borra ni pidiéndola por id.
      await descartarFotoHuerfana(fPendRech);
      var filas = await db.query('fotos_cola',
          where: 'id=?', whereArgs: [fPendRech]);
      expect(filas, hasLength(1));
      await descartarFotoHuerfana(fError);
      filas = await db.query('fotos_cola',
          where: 'id=?', whereArgs: [fError]);
      expect(filas, isEmpty);
    });
  });
}
