/// 1.45 — Avisos entre apps (P-1…P-6): el acumulador por
/// autor, la gramática, la visibilidad por rol al cierre y
/// la prueba de pre-existencia (existia) del espejo.
///
/// Reglas bajo prueba (DISENO + ADJUDICACION del frente):
/// - Solo cuentan filas NUEVAS (existia == false) de OTRO
///   autor; lo propio, lo editado y lo nacido anulado, no.
/// - Un pago contado que se anula antes del «visto» sale
///   del acumulador (E-5d).
/// - Sin autor → cubo «sistema», visible solo para el dueño.
/// - El entrenador solo ve pagos de otros sobre SUS
///   clientes, resuelto al cierre (E-5c).
/// - La línea de anticipada no lleva cifra (E-4).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/avisos_actividad.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _dueno = 735772141;
const _gabriel = 1403501391;
const _duany = 969869611;

Map<String, dynamic> _pago({
  required int tid,
  int cliente = 900,
  bool anulado = false,
  String nombre = 'Gabriel',
}) =>
    {
      'telegram_user_id': tid,
      'registrado_por': nombre,
      'cliente_id': cliente,
      'monto': 4000,
      'anulado': anulado,
    };

Future<Map<String, dynamic>> _estado() async {
  // A10-03·b: el estado v2 vive partido (cabecera + una
  // fila meta por autor); el ayudante lo recompone en la
  // misma forma que leía del JSON único v1.
  final cabCruda =
      await LocalDb.instance.getMeta('avisos_act_v2_cab');
  final cab = jsonDecode(cabCruda!) as Map<String, dynamic>;
  final autores = <String, dynamic>{};
  for (final c in (cab['claves'] as List? ?? const [])) {
    final crudoAutor = await LocalDb.instance
        .getMeta('avisos_act_v2_autor_$c');
    if (crudoAutor != null && crudoAutor.isNotEmpty) {
      autores['$c'] = jsonDecode(crudoAutor);
    }
  }
  return {
    'usuario': cab['usuario'],
    'autores': autores,
    'vistos': cab['vistos'] ?? <String, dynamic>{},
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('gramática y ventanas (puro)', () {
    test('dueño: pagos + inscripciones + anticipada sin cifra', () {
      final c = componerCuerpoAviso(
        pagos: 3,
        inscripciones: 1,
        ant: 'parcial',
        esAdmin: true,
        marcoAusencia: false,
      );
      expect(c, '3 pagos nuevos · 1 inscripción nueva · '
          'usó parte de su anticipada.');
    });

    test('dueño: singular y anticipada completa', () {
      expect(
        componerCuerpoAviso(
          pagos: 1,
          inscripciones: 0,
          ant: 'completa',
          esAdmin: true,
          marcoAusencia: false,
        ),
        '1 pago nuevo · usó toda su anticipada.',
      );
    });

    test('entrenador: solo pagos de clientes tuyos', () {
      expect(
        componerCuerpoAviso(
          pagos: 2,
          inscripciones: 5,
          ant: 'parcial',
          esAdmin: false,
          marcoAusencia: false,
        ),
        'Registró 2 pagos de clientes tuyos.',
      );
    });

    test('marco de ausencia y cuerpo vacío', () {
      expect(
        componerCuerpoAviso(
          pagos: 1,
          inscripciones: 0,
          ant: null,
          esAdmin: true,
          marcoAusencia: true,
        ),
        'Mientras no abrías la app: 1 pago nuevo.',
      );
      expect(
        componerCuerpoAviso(
          pagos: 0,
          inscripciones: 0,
          ant: null,
          esAdmin: true,
          marcoAusencia: false,
        ),
        '',
      );
    });

    test('silencio nocturno 22:00–07:00 (E-3)', () {
      DateTime h(int hora) => DateTime(2026, 12, 5, hora);
      expect(enSilencioNocturnoAvisos(h(21)), isFalse);
      expect(enSilencioNocturnoAvisos(h(22)), isTrue);
      expect(enSilencioNocturnoAvisos(h(23)), isTrue);
      expect(enSilencioNocturnoAvisos(h(0)), isTrue);
      expect(enSilencioNocturnoAvisos(h(6)), isTrue);
      expect(enSilencioNocturnoAvisos(h(7)), isFalse);
      expect(enSilencioNocturnoAvisos(h(12)), isFalse);
    });

    test('marcaVerdad y claves de autor', () {
      expect(marcaVerdad(true), isTrue);
      expect(marcaVerdad(1), isTrue);
      expect(marcaVerdad('1'), isTrue);
      expect(marcaVerdad(0), isFalse);
      expect(marcaVerdad(null), isFalse);
      expect(claveAutorDeTid(_gabriel), 'tid:$_gabriel');
      expect(tidDeClaveAutor('tid:$_gabriel'), _gabriel);
      expect(tidDeClaveAutor(claveAutorSistema), isNull);
    });
  });

  group('acumulador y emisión (BD de test)', () {
    final mostradas = <Map<String, dynamic>>[];
    var permiso = true;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', anonKey: 'dummy');
      TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('ironbody/recordatorios'),
        (call) async {
          if (call.method == 'tienePermisoNotificacion') {
            return permiso;
          }
          if (call.method == 'mostrarAhora') {
            mostradas.add(
                Map<String, dynamic>.from(call.arguments as Map));
          }
          return null;
        },
      );
    });

    setUp(() async {
      mostradas.clear();
      permiso = true;
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    test('existia: la pre-existencia sale de verificarCambiosMirror',
        () async {
      final db = await LocalDb.instance.db;
      await db.insert('pagos', {
        'id': 501,
        'data': jsonEncode({'id': 501, 'monto': 100}),
        'sync_seq': 7,
      });
      final r = await LocalDb.instance.verificarCambiosMirror(
        'pagos',
        [
          {'id': 501, 'dataJson': jsonEncode({'id': 501, 'monto': 200})},
          {'id': 502, 'dataJson': jsonEncode({'id': 502, 'monto': 200})},
        ],
      );
      expect(r[501]?['existia'], isTrue);
      expect(r[502]?['existia'], isFalse);
      final s = await LocalDb.instance.verificarCambioMirror(
          'pagos', 501, jsonEncode({'id': 501, 'monto': 300}));
      expect(s['existia'], isTrue);
    });

    test('cuenta solo lo nuevo de otro autor', () async {
      final a = AvisosActividad.instance;
      var tocados = await a.registrarFilas('pagos', [
        (id: 1, fila: _pago(tid: _gabriel), existia: false),
        (id: 2, fila: _pago(tid: _dueno), existia: false), // mío
        (id: 3, fila: _pago(tid: _gabriel), existia: true), // edición
        (id: 4, fila: _pago(tid: _gabriel, anulado: true), existia: false),
      ], miTid: _dueno);
      expect(tocados, {'tid:$_gabriel'});
      final est = await _estado();
      final autores = est['autores'] as Map<String, dynamic>;
      final cubo = autores['tid:$_gabriel'] as Map<String, dynamic>;
      expect((cubo['pagos'] as List).length, 1);
      expect(autores.containsKey('tid:$_dueno'), isFalse);
    });

    test('sin autor → cubo sistema; inscripción cuenta; borrado no',
        () async {
      final a = AvisosActividad.instance;
      await a.registrarFilas('pagos', [
        (
          id: 9,
          fila: {'cliente_id': 900, 'monto': 100},
          existia: false,
        ),
      ], miTid: _dueno);
      await a.registrarFilas('clientes', [
        (
          id: 900,
          fila: {
            'registrado_por': _duany,
            'registrado_por_nombre': 'Duany',
          },
          existia: false,
        ),
        (
          id: 901,
          fila: {'registrado_por': _duany, 'borrado': true},
          existia: false,
        ),
      ], miTid: _dueno);
      final est = await _estado();
      final autores = est['autores'] as Map<String, dynamic>;
      expect(autores.containsKey(claveAutorSistema), isTrue);
      final cuboD = autores['tid:$_duany'] as Map<String, dynamic>;
      expect(cuboD['insc'], 1);
    });

    test('E-5d: el pago contado que se anula sale del acumulador',
        () async {
      final a = AvisosActividad.instance;
      await a.registrarFilas('pagos', [
        (id: 7, fila: _pago(tid: _gabriel), existia: false),
      ], miTid: _dueno);
      final tocados = await a.registrarFilas('pagos', [
        (id: 7, fila: _pago(tid: _gabriel, anulado: true), existia: true),
      ], miTid: _dueno);
      expect(tocados, {'tid:$_gabriel'});
      final est = await _estado();
      final cubo = (est['autores'] as Map<String, dynamic>)[
          'tid:$_gabriel'] as Map<String, dynamic>;
      expect((cubo['pagos'] as List).length, 0);
    });

    test('semillas por tabla (E-5e)', () async {
      final a = AvisosActividad.instance;
      expect(await a.semillasCompletas(), isFalse);
      await a.plantarSemilla('pagos');
      expect(await a.semillaOk('pagos'), isTrue);
      expect(await a.semillasCompletas(), isFalse);
      await a.plantarSemilla('clientes');
      expect(await a.semillasCompletas(), isTrue);
    });

    test('cierre del dueño: pinta al autor tocado con su nombre',
        () async {
      final a = AvisosActividad.instance;
      await a.registrarFilas('pagos', [
        (id: 1, fila: _pago(tid: _gabriel), existia: false),
        (id: 2, fila: _pago(tid: _gabriel), existia: false),
      ], miTid: _dueno);
      await a.cerrarCorrida(
        tocados: {'tid:$_gabriel'},
        miTid: _dueno,
        esAdmin: true,
        enFondo: false,
      );
      expect(mostradas.length, 1);
      expect(mostradas.single['titulo'], 'Gabriel');
      expect(mostradas.single['texto'], '2 pagos nuevos.');
      expect('${mostradas.single['ruta']}',
          contains('autor=$_gabriel'));
      // Sin autores tocados no se re-pinta (contrato de
      // descarte de E-7: descartar no re-emite en vacío).
      await a.cerrarCorrida(
        tocados: const {},
        miTid: _dueno,
        esAdmin: true,
        enFondo: false,
      );
      expect(mostradas.length, 1);
    });

    test('cierre del entrenador: solo pagos sobre SUS clientes',
        () async {
      final db = await LocalDb.instance.db;
      // Cliente 900 lo inscribió Duany (el que mira); el 901, otro.
      await db.insert('clientes', {
        'id': 900,
        'data': jsonEncode({'id': 900, 'registrado_por': _duany}),
        'sync_seq': 3,
      });
      await db.insert('clientes', {
        'id': 901,
        'data': jsonEncode({'id': 901, 'registrado_por': _gabriel}),
        'sync_seq': 3,
      });
      final a = AvisosActividad.instance;
      await a.registrarFilas('pagos', [
        (id: 1, fila: _pago(tid: _gabriel, cliente: 900), existia: false),
        (id: 2, fila: _pago(tid: _gabriel, cliente: 901), existia: false),
        (id: 3, fila: _pago(tid: _gabriel, cliente: 900), existia: false),
      ], miTid: _duany);
      await a.cerrarCorrida(
        tocados: {'tid:$_gabriel'},
        miTid: _duany,
        esAdmin: false,
        enFondo: false,
      );
      expect(mostradas.length, 1);
      expect(mostradas.single['texto'],
          'Registró 2 pagos de clientes tuyos.');
    });

    test('sin permiso de notificaciones no se pinta nada', () async {
      permiso = false;
      final a = AvisosActividad.instance;
      await a.registrarFilas('pagos', [
        (id: 1, fila: _pago(tid: _gabriel), existia: false),
      ], miTid: _dueno);
      await a.cerrarCorrida(
        tocados: {'tid:$_gabriel'},
        miTid: _dueno,
        esAdmin: true,
        enFondo: false,
      );
      expect(mostradas, isEmpty);
    });
  });
}
