/// Tests cazadores de las correcciones de Argón M5 (Turnos y
/// nómina) sobre integra-139, según ADJUDICACION_M5.md.
/// Un grupo por corrección; cada test nace contra el defecto
/// adjudicado (fallaría sin la corrección).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/nomina_foto.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  group('M5-01 libroAdelantos excluye la anulación en cola', () {
    test('puro: el ítem marcado no descuenta pero sigue en items',
        () {
      final libro = libroAdelantos(
        eventos: [
          {
            'mes_nomina': '2026-10',
            'monto': 2000,
            'fecha': '2026-10-15',
            'anulacion_pendiente': 1,
          },
          {
            'mes_nomina': '2026-10',
            'monto': 500,
            'fecha': '2026-10-16',
          },
        ],
        brutoPorMes: {'2026-10': 3000},
        comisionesPorMes: const {},
        hastaMes: '2026-10',
      );
      final m = libro.single;
      // Sin la corrección: adelantos = 2500 y neto = 500.
      expect(m.adelantos, 500);
      expect(m.neto, 2500);
      // La fila sigue visible (la UI la pinta con su marca).
      expect(m.items.length, 2);
    });

    test(
        'integración: anular 2.000 en cola → eventosDe lo marca y '
        'el libro ya no lo descuenta ANTES de ningún pull', () async {
      await _abrirDbVacia();
      final d = await LocalDb.instance.db;
      await d.insert('adelantos', {
        'id': 7,
        'data': jsonEncode({
          'id': 7,
          'entrenador': 'duany',
          'mes_nomina': '2026-10',
          'monto': 2000,
          'fecha': '2026-10-20',
        }),
        'sync_seq': 1,
      });
      await AdelantosService.instance.anular(7);
      final eventos =
          await AdelantosService.instance.eventosDe('duany');
      expect(eventos.single['anulacion_pendiente'], 1,
          reason: 'la marca de anulación en cola debe existir');
      final libro = libroAdelantos(
        eventos: eventos,
        brutoPorMes: {'2026-10': 30000},
        comisionesPorMes: const {},
        hastaMes: '2026-10',
      );
      // Sin la corrección: adelantos = 2000, neto = 28000.
      expect(libro.single.adelantos, 0);
      expect(libro.single.neto, 30000);
    });

    test(
        'integración: la foto del mes (la que nace al liquidar) '
        'ya no congela el descuento fantasma', () async {
      await _abrirDbVacia();
      final d = await LocalDb.instance.db;
      await d.insert('adelantos', {
        'id': 7,
        'data': jsonEncode({
          'id': 7,
          'entrenador': 'duany',
          'mes_nomina': '2026-10',
          'monto': 2000,
          'fecha': '2026-10-20',
        }),
        'sync_seq': 1,
      });
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'id': 'duany',
              'username': 'duany',
              'nombre': 'Duany',
              'telegram_id': 969869611,
            },
          ]));
      await AdelantosService.instance.anular(7);
      // fotoNominaMes es la fuente de la que la liquidación
      // (nomina.dart) compone el snapshot: libroF.adelantos es
      // el componente «adelantos» del snapshot.
      final foto = await fotoNominaMes('2026-10');
      final libroMes = foto.libroMes['duany'];
      expect(libroMes, isNotNull);
      // Sin la corrección: adelantos = 2000 y deudaSaliente =
      // 2000 (bruto 0): el snapshot nacería con el fantasma.
      expect(libroMes!.adelantos, 0);
      expect(libroMes.deudaSaliente, 0);
    });
  });
}
