/// Carril corr139-g1 — Correcciones adjudicadas G1 (Directorio)
/// de la oleada Gestión 1.39. Cada grupo cita su nº del
/// consolidado (ADJUDICACION_OLEADA_GESTION.md) y su hallazgo
/// G1 (g01_directorio/ADJUDICACION_G1.md).
///
/// Arnés: siembra por el camino real del pull (upsertMirror,
/// que mantiene clientes_fts), como yunque_exh_c_test.
/// Sin sesión = entrenador (AuthService().isOwner == false).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actividad_cliente.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/listas.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

List<int> _ids(List<Map<String, dynamic>> r) =>
    [for (final c in r) (c['id'] as num).toInt()];

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  LocalDb.nombreArchivoDbForzado = 'test_corr139_g1.db';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_corr139_g1.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  group('Nº30 (G1-01) · protegidos fuera de buscarClientes '
      'para el no-dueño, sea la consulta que sea', () {
    Future<void> sembrar() async {
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 1, {
        'id': 1,
        'nombre': 'Ana Protegida',
        'estado': 'activo',
        'carnet': '90010112345',
        // Fijo (empieza por 4): su prefijo casa por la columna
        // `telefonos` del FTS sin activar la puerta «numérica»
        // (que exige prefijo móvil 5/6 o cadena solo-dígitos) —
        // es EL caso adjudicado en G1-01.
        'telefono': '42223344',
        'movil': '55112233',
        'protegido': 1,
        'pagado_hasta': '2027-01-01',
      }, 101);
      await db.upsertMirror('clientes', 2, {
        'id': 2,
        'nombre': 'Ana Normal',
        'estado': 'activo',
        'carnet': '88020254321',
        'telefono': '43334455',
        'protegido': 0,
        'pagado_hasta': '2027-01-01',
      }, 102);
    }

    test('la sesión del arnés no es la del dueño', () {
      expect(AuthService().isOwner, isFalse);
    });

    test('consulta MIXTA nombre+prefijo de fijo: el '
        'protegido NO aparece', () async {
      await sembrar();
      // «ana 4222»: esNumerica es FALSA (los dígitos no
      // empiezan por 5/6 ni la consulta es solo dígitos) y el
      // FTS casa «ana» en el nombre y «4222» como prefijo de
      // la columna `telefonos`. Con la puerta vieja el
      // protegido salía; con la nueva, nunca.
      final r = await buscarClientes('ana 4222');
      expect(_ids(r), isNot(contains(1)),
          reason: 'la consulta mixta no debe resucitar al '
              'protegido por la columna telefonos del FTS');
      // La misma consulta mixta SÍ encuentra a la normal por
      // su fijo: la vía funciona, lo que cambia es el filtro.
      expect(_ids(await buscarClientes('ana 4333')),
          contains(2));
    });

    test('consulta SOLO por nombre: el protegido tampoco '
        'aparece para el no-dueño (regla dura del carril)',
        () async {
      await sembrar();
      final r = await buscarClientes('Ana Protegida');
      expect(_ids(r), isNot(contains(1)));
    });

    test('la clienta normal sigue apareciendo por nombre',
        () async {
      await sembrar();
      expect(_ids(await buscarClientes('Ana Normal')),
          contains(2));
    });
  });

  group('Nº73 (G1-02) · cuentas de prueba fuera de la pestaña '
      '«Al día» de Vencimientos', () {
    test('ni por id (239) ni por teléfono de banco (510000xx)',
        () async {
      final hoy = DateTime.parse(hoyHabanaIso());
      final futuro = _iso(hoy.add(const Duration(days: 10)));
      Future<void> sembrar(int id, Map<String, dynamic> extra) =>
          LocalDb.instance.upsertMirror('clientes', id, {
            'id': id,
            'nombre': 'Cliente $id',
            'estado': 'activo',
            'pagado_hasta': futuro,
            ...extra,
          }, 100 + id);
      await sembrar(10, {});
      await sembrar(239, {}); // id de prueba de Jc
      await sembrar(11, {'telefono': '51000012'}); // rango banco
      await sembrar(12, {'telefono': '50000034'}); // rango banco
      final pestana = _ids(await clientesAlDiaPestana());
      expect(pestana, contains(10));
      expect(pestana, isNot(contains(239)),
          reason: 'la cuenta de prueba vigente no cae en «Al día»');
      expect(pestana, isNot(contains(11)));
      expect(pestana, isNot(contains(12)));
    });
  });

  group('Nº34 (G1-13) · purgarTodo borra también el índice '
      'fb23_indice', () {
    ActividadCliente fila() => ActividadCliente(
          fuente: 'sesion',
          idOrigen: 1,
          actor: null,
          accion: 'sesion_subida',
          detalle: const {},
          creadoEn: DateTime.utc(2026, 11, 8),
        );

    test('con caché presente: fotos E índice fuera', () async {
      final svc = ActividadClienteService();
      await svc.guardarCache(11, [fila()], DateTime.utc(2026, 11, 8));
      await svc.guardarCache(12, [fila()], DateTime.utc(2026, 11, 8));
      expect(await LocalDb.instance.getMeta('fb23_indice'),
          isNotNull);
      await svc.purgarTodo();
      expect(await svc.leerCache(11), isNull);
      expect(await svc.leerCache(12), isNull);
      expect(await LocalDb.instance.getMeta('fb23_indice'), isNull,
          reason: 'el índice de clientes auditados no sobrevive '
              'al cierre de sesión');
    });

    test('SIN fotos en caché (solo índice): la purga no sale '
        'temprano y borra el índice igual', () async {
      await LocalDb.instance.setMeta('fb23_indice', '[11, 12]');
      final svc = ActividadClienteService();
      await svc.purgarTodo();
      expect(await LocalDb.instance.getMeta('fb23_indice'), isNull);
    });
  });

  group('Nº72 (G1-03) · recolocación del cobrado por bandas',
      () {
    test('bandaColocacionCobro enruta cada nuevo estado a su '
        'pestaña (nunca todo a «Al día»)', () {
      final hoy = DateTime.parse(hoyHabanaIso());
      String en(int dias) => _iso(hoy.add(Duration(days: dias)));
      expect(bandaColocacionCobro(null), 'sf',
          reason: 'sin fecha → grupo sin fecha');
      expect(bandaColocacionCobro(en(-45)), 'p30');
      expect(bandaColocacionCobro(en(-31)), 'p30');
      expect(bandaColocacionCobro(en(-30)), 'm30');
      expect(bandaColocacionCobro(en(-1)), 'm30');
      expect(bandaColocacionCobro(en(0)), 'hoy');
      expect(bandaColocacionCobro(en(1)), 'pv');
      expect(bandaColocacionCobro(en(3)), 'pv');
      expect(bandaColocacionCobro(en(4)), 'ad');
      expect(bandaColocacionCobro(en(30)), 'ad');
    });
  });

  group('Nº74 (G1-04) · aproximados marcados y tras los '
      'exactos', () {
    test('buscarClientes marca aproximado=true SOLO en las '
        'filas del fallback tipográfico', () async {
      final db = LocalDb.instance;
      await db.upsertMirror('clientes', 21, {
        'id': 21,
        'nombre': 'Jose Angel',
        'estado': 'activo',
        'telefono': '55551111',
        'pagado_hasta': '2027-01-01',
      }, 121);
      // Exacta: sin marca.
      final exactas = await buscarClientes('jose angel');
      expect(_ids(exactas), contains(21));
      expect(exactas.firstWhere((c) => c['id'] == 21)['aproximado'],
          isNot(true));
      // Typo (distancia 1): entra por el fallback, marcada.
      final typo = await buscarClientes('josee angel');
      expect(_ids(typo), contains(21),
          reason: 'el fallback tipográfico sigue encontrando');
      expect(typo.firstWhere((c) => c['id'] == 21)['aproximado'],
          isTrue,
          reason: 'la fila del fallback lleva la marca');
      // La marca no contamina la fila del padrón: la exacta
      // posterior sigue sin marca.
      final otra = await buscarClientes('jose angel');
      expect(otra.firstWhere((c) => c['id'] == 21)['aproximado'],
          isNot(true));
    });

    test('aproximadosAlFinal: partición estable, exactos '
        'primero', () {
      final filas = <Map<String, dynamic>>[
        {'id': 1, 'aproximado': true},
        {'id': 2},
        {'id': 3, 'aproximado': true},
        {'id': 4},
      ];
      expect(_ids(aproximadosAlFinal(filas)), [2, 4, 1, 3]);
      expect(_ids(aproximadosAlFinal(filas.sublist(1))), [2, 4, 3]);
    });
  });

  group('Nº78 (G1-11) · recientes de la Lupa sin eliminados '
      'ni protegidos', () {
    final clientes = <Map<String, dynamic>>[
      {'id': 1, 'nombre': 'Normal', 'estado': 'activo'},
      {'id': 2, 'nombre': 'Borrado', 'estado': 'eliminado'},
      {
        'id': 3,
        'nombre': 'Protegido',
        'estado': 'activo',
        'protegido': 1,
      },
    ];

    test('para el no-dueño solo queda el normal', () {
      final v = recientesClientesVisiblesLupa(
          ['cliente:1', 'cliente:2', 'cliente:3'], clientes,
          esDueno: false);
      expect(v, ['cliente:1'],
          reason: 'eliminado fuera siempre; protegido fuera '
              'para el no-dueño');
    });

    test('para el dueño el eliminado también queda fuera y '
        'el protegido se queda', () {
      final v = recientesClientesVisiblesLupa(
          ['cliente:1', 'cliente:2', 'cliente:3'], clientes,
          esDueno: true);
      expect(v, ['cliente:1', 'cliente:3']);
    });
  });
}
