/// Yunque de cambios 1.36 · C4-01/C4-02/C4-03/C5-01 — la
/// principal dice la frescura de sync UNA sola vez, la
/// Zona 1 del dueño no deja hueco en doble cero y el
/// nombre de `pendientePorEntrenador` es el mejor
/// disponible, no el primero que llegó:
///
/// - C4-01: la tarjeta «Mi Turno Hoy» del entrenador
///   pintaba la frescura larga del espejo además de la
///   línea de contexto (`home-act`) de la misma pantalla.
/// - C4-02: en doble cero, `_zonaDinero` devolvía un
///   shrink pero `_VistaHoyDueno` lo envolvía igual en
///   Padding + ItemCascada: quedaba la banda vacía que
///   136-1082 sí eliminó en el entrenador.
/// - C4-03: el comentario de Mi Día justificaba la
///   ausencia del SyncBanner con una píldora que 136-157
///   retiró en la propia 1.36.
/// - C5-01: `entrada()` congelaba el nombre de la primera
///   fila (putIfAbsent): un respaldo débil (el tid crudo
///   o el genérico) nunca mejoraba con el nombre real de
///   una fila posterior del mismo entrenador.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('C4 · principal', () {
    test('C4-01: la frescura del espejo ya no vive en la '
        'tarjeta del entrenador (queda solo home-act)', () {
      final s = _src('lib/ui/home.dart');
      expect(s.contains('_lineaFrescuraEspejo'), isFalse,
          reason: 'la línea larga se jubila entera: llamada '
              'y método; la frescura se dice una vez, en la '
              'línea de contexto');
      expect(s.contains("ValueKey('home-act')"), isTrue);
    });

    test('C4-02: la banda del dinero del dueño es '
        'anulable y la vista la omite sin hueco', () {
      // Reconciliación E3-G (dirección G-A aprobada por
      // Jc el 2026-11-26): la Zona 1 es la banda del
      // dinero y su slot en la vista se llama «dinero»;
      // el contrato C4-02 —anulable y omitida sin
      // hueco— es el mismo.
      final s = _src('lib/ui/home.dart');
      // Acotado a la clase del dueño: la del entrenador ya
      // declara su finanzas anulable desde 136-1082 y un
      // censo sin acotar pasaría en falso.
      final i = s.indexOf('class _VistaHoyDueno');
      final j = s.indexOf('class _VistaHoyEntrenador');
      expect(i, greaterThanOrEqualTo(0));
      expect(j, greaterThan(i));
      final bloque = s.substring(i, j);
      expect(bloque.contains('final Widget? dinero;'), isTrue,
          reason: '_VistaHoyDueno acepta la banda nula '
              'como la del entrenador desde 136-1082');
      expect(bloque.contains('dinero != null'), isTrue,
          reason: 'sin contenido no hay KeyedSubtree ni '
              'Padding: la sección no existe');
    });

    test('C4-03: el comentario de Mi Día ya no invoca la '
        'píldora retirada', () {
      final s = _src('lib/ui/mi_dia.dart');
      expect(s.contains('píldora de sync siempre visible'),
          isFalse);
    });
  });

  group('C5-01 · el nombre de pendientePorEntrenador mejora',
      () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
    });

    setUp(() async {
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    test('una fila posterior con el nombre real sustituye '
        'al respaldo débil de la primera', () async {
      final hoy = hoyHabanaIso();
      final db = LocalDb.instance;
      // Primera fila del entrenador 111: sin nombre en el
      // directorio ni en la fila; el respaldo es el tid
      // crudo que trae registrado_por.
      await db.upsertMirror('pagos', 1, {
        'id': 1,
        'cliente_id': 8,
        'monto': 100,
        'fecha': hoy,
        'metodo': 'efectivo',
        'telegram_user_id': 111,
        'entregado': 0,
        'registrado_por': '111',
      }, 1);
      // Segunda fila del mismo entrenador: trae el nombre.
      await db.upsertMirror('pagos', 2, {
        'id': 2,
        'cliente_id': 8,
        'monto': 100,
        'fecha': hoy,
        'metodo': 'efectivo',
        'telegram_user_id': 111,
        'entregado': 0,
        'registrado_por_nombre': 'Duany Real',
      }, 2);

      final filas = await pendientePorEntrenador();
      expect(filas, hasLength(1));
      expect(filas.single['nombre'], 'Duany Real',
          reason: 'la cadena de nombre es «la mejor '
              'disponible», no «la primera disponible»');
      expect(filas.single['total'], 200.0);
      expect(filas.single['n'], 2);
    });
  });
}
