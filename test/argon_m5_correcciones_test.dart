/// Tests cazadores de las correcciones de Argón M5 (Turnos y
/// nómina) sobre integra-139, según ADJUDICACION_M5.md.
/// Un grupo por corrección; cada test nace contra el defecto
/// adjudicado (fallaría sin la corrección).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/cierre_automatico.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/nomina_calc.dart';
import 'package:ironbody_gym/nomina_foto.dart';
import 'package:ironbody_gym/nomina_precalc.dart';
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
  // La BD vive en un archivo compartido entre archivos de
  // test: sin cerrar la conexión, el archivo siguiente
  // hereda esta BD viva aunque borre el archivo (lo cazó el
  // contraste con nomina_precalc_test: su «mes vacío» veía
  // el pago del mes actual sembrado aquí). Patrón de la
  // casa: cerrar al terminar cada test.
  tearDown(() async {
    try {
      await (await LocalDb.instance.db).close();
    } catch (_) {}
  });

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

  group('M5-02 la vía segura del conteo no puentea el fallo', () {
    test('camino sano: asegurarSeguro devuelve el conteo real',
        () async {
      await _abrirDbVacia();
      final pref = NominaCalc.prefMesActual();
      final d = await LocalDb.instance.db;
      await d.insert('pagos', {
        'id': 1,
        'data': jsonEncode({
          'id': 1,
          'cliente_id': 10,
          'fecha': '$pref-15',
          'periodo': 'mensual',
          'monto': 2000,
        }),
        'sync_seq': 1,
        'fecha': '$pref-15',
        'cliente_id': 10,
        'telegram_user_id': 111,
        'metodo': 'efectivo',
      });
      expect(await NominaPrecalc.instance.asegurarSeguro(pref), 1);
      expect(await NominaPrecalc.instance.asegurar(pref), 1);
    });

    test(
        'espejo de pagos ilegible: asegurarSeguro devuelve null '
        '(asegurar sigue devolviendo el 0 de pantalla)', () async {
      await _abrirDbVacia();
      final pref = NominaCalc.prefMesActual();
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE pagos');
      // Sin la corrección no existía vía segura: la pantalla
      // componía con el 0 puenteado.
      expect(await NominaPrecalc.instance.asegurarSeguro(pref),
          isNull);
      expect(await NominaPrecalc.instance.asegurar(pref), 0);
    });

    test('usuarios_apk corrupto: fotoNominaMes SEÑALA el fallo',
        () async {
      await _abrirDbVacia();
      await LocalDb.instance
          .setMeta('usuarios_apk', '{json roto');
      // Sin la corrección: la foto salía con las personas
      // vacías, en silencio.
      await expectLater(fotoNominaMes('2026-10'),
          throwsA(isA<StateError>()));
    });

    test('espejo de servicios ilegible: fotoNominaMes lo SEÑALA',
        () async {
      await _abrirDbVacia();
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE servicio_ventas');
      // Sin la corrección: la foto salía con las comisiones a
      // cero, en silencio.
      await expectLater(fotoNominaMes('2026-10'),
          throwsA(isA<StateError>()));
    });
  });

  group('M5-06 auto-cierre fail-closed', () {
    test('tarde sin cierre_2 no cierra ni con cierre_1 vencido',
        () {
      // Sábado: abierto, cierre_1 13:00, SIN cierre_2.
      final horarios = <Map<String, dynamic>>[
        {
          'dia_semana': 6,
          'abierto': true,
          'cierre_1': '13:00',
        },
      ];
      // Sin la corrección: el fallback a cierre_1 devolvía
      // true a las 13:31 (cerraba la tarde con la hora de la
      // mañana).
      expect(
        debeAutoCerrarTurno(
          fechaTurno: '2026-10-24', // sábado
          turno: 'Tarde',
          horarios: horarios,
          ahora: DateTime(2026, 10, 24, 13, 31),
        ),
        isFalse,
      );
      // Con cierre_2 configurado, la tarde sí cierra a su hora.
      final conCierre2 = <Map<String, dynamic>>[
        {
          'dia_semana': 6,
          'abierto': true,
          'cierre_1': '13:00',
          'cierre_2': '20:00',
        },
      ];
      expect(
        debeAutoCerrarTurno(
          fechaTurno: '2026-10-24',
          turno: 'Tarde',
          horarios: conCierre2,
          ahora: DateTime(2026, 10, 24, 20, 31),
        ),
        isTrue,
      );
    });
  });

  group('M5-03 huella v7', () {
    Future<void> sembrarPago(Map<String, dynamic> extra) async {
      await _abrirDbVacia();
      final d = await LocalDb.instance.db;
      await d.insert('pagos', {
        'id': 1,
        'data': jsonEncode({
          'id': 1,
          'cliente_id': 9,
          'fecha': '2026-10-05',
          'periodo': 'mensual',
          'monto': 2000,
          'metodo': 'efectivo',
          'telegram_user_id': 111,
          'anulado': 0,
          ...extra,
        }),
        'sync_seq': 1,
        'fecha': '2026-10-05',
        'cliente_id': 9,
        'telegram_user_id': 111,
        'metodo': 'efectivo',
      });
    }

    test('cambiar SOLO anulada/estado de la fila mueve la '
        'huella', () async {
      await sembrarPago({'anulada': 0, 'estado': 'confirmado'});
      final h1 = await NominaPrecalc.instance.huella();
      expect(h1, startsWith('v7|'));
      final d = await LocalDb.instance.db;
      final filas = await d.query('pagos', where: 'id = 1');
      final data = jsonDecode('${filas.single['data']}')
          as Map<String, dynamic>;
      data['anulada'] = 1;
      await d.update('pagos', {'data': jsonEncode(data)},
          where: 'id = 1');
      final h2 = await NominaPrecalc.instance.huella();
      // Sin la corrección la tupla no llevaba anulada y la
      // huella salía idéntica: la caché vieja seguía viva.
      expect(h2, isNot(h1));
      data['anulada'] = 0;
      data['estado'] = 'anulada';
      await d.update('pagos', {'data': jsonEncode(data)},
          where: 'id = 1');
      final h3 = await NominaPrecalc.instance.huella();
      expect(h3, isNot(h1));
    });

    test('una anulación EN COLA sin marca en el espejo mueve '
        'la huella', () async {
      await sembrarPago({'anulada': 0, 'estado': 'confirmado'});
      final h1 = await NominaPrecalc.instance.huella();
      // Inserción CRUDA en la cola: el camino amable
      // (queueOp) marca anulado=1 en el espejo en la misma
      // transacción y la huella ya lo veía por la tupla; el
      // hueco adjudicado es la op que está en cola SIN esa
      // marca (p. ej. re-encolada o de un camino sin espejo):
      // el conteo la descuenta vía pagosAnuladosEnCola pero
      // la huella v6 no la miraba y servía la caché vieja.
      final d = await LocalDb.instance.db;
      await d.insert('ops_queue', {
        'op_uuid': 'm503-anular-1',
        'tipo': 'anular_pago',
        'payload': jsonEncode({'pago_id': 1, 'cliente_id': 9}),
        'estado': 'pendiente',
        'creada_ts': 1,
      });
      final h2 = await NominaPrecalc.instance.huella();
      expect(h2, isNot(h1));
    });
  });
}
