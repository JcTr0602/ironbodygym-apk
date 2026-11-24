/// Test 1.39 (Argón GSYNC-PANTALLA GD-09, compleción en
/// detallesDeOp) — ni identificadores ni claves crudas
/// en los detalles de una op.
///
/// La adjudicación añade a las patas plenas de GD-09:
/// nombreCliente devolvía «ID 5» cuando el nombre no se
/// resolvía, y la rama de incidencia imprimía
/// payload['tipo'] y payload['estado'] crudos. Ahora: sin
/// nombre resoluble la línea «Cliente:» no sale; el tipo
/// de la incidencia se nombra desde su catálogo
/// (incidencias_tipos) o no sale; el estado pasa por
/// etiquetaEstadoIncidencia.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _preparar() async {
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
  return LocalDb.instance.db;
}

Map<String, dynamic> _op(String tipo, Map<String, dynamic> payload) => {
      'op_uuid': 'op-gd09b-$tipo',
      'tipo': tipo,
      'payload': jsonEncode(payload),
      'estado': 'error',
    };

void main() {
  group('GD-09 compleción: detallesDeOp sin crudos', () {
    test('pago de un cliente no resoluble: sin «ID n» y '
        'sin línea de cliente', () async {
      await _preparar();
      final d = await detallesDeOp(
          _op('pago_mensual', {'cliente_id': 999, 'monto': 2000}));
      expect(d.any((l) => l.contains('ID 999')), isFalse,
          reason: 'el identificador crudo no se pinta');
      expect(d.any((l) => l.startsWith('Cliente:')), isFalse,
          reason: 'sin nombre resoluble, la línea no sale');
      expect(d, contains('Monto: 2.000 CUP'));
    });

    test('incidencia: tipo por su nombre del catálogo y '
        'estado humanizado', () async {
      final db = await _preparar();
      await db.insert('incidencias_tipos', {
        'id': 'tipo-gd09',
        'nombre': 'Equipo roto',
      });
      final d = await detallesDeOp(_op('incidencia', {
        'descripcion': 'La caminadora 2 no enciende',
        'tipo': 'tipo-gd09',
        'estado': 'en_proceso',
      }));
      expect(d, contains('Descripción: La caminadora 2 no enciende'));
      expect(d, contains('Tipo: Equipo roto'));
      expect(d, contains('Estado: En proceso'));
      expect(d.any((l) => l.contains('tipo-gd09')), isFalse);
      expect(d.any((l) => l.contains('en_proceso')), isFalse);
    });

    test('incidencia con tipo no resoluble: la línea '
        '«Tipo:» no sale', () async {
      await _preparar();
      final d = await detallesDeOp(_op('incidencia', {
        'descripcion': 'Sin tipo conocido',
        'tipo': 'tipo-que-no-existe',
        'estado': 'resuelta',
      }));
      expect(d.any((l) => l.startsWith('Tipo:')), isFalse);
      expect(d, contains('Estado: Resuelta'));
    });
  });
}
