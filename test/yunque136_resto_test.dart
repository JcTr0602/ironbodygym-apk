/// Yunque de cambios 1.36 · correcciones sueltas de E3:
///
/// - C2-02: la `SessionExpired` que `_subirFotoSimple`
///   relanza (136-07) se volvía a tragar en dos llamadores
///   sin disparar `_sesionVencida()`: la foto de la cola
///   quemaba intento como «reintentable» ordinario y el
///   lote de incidencias moría en un catch genérico.
/// - C7-01: el recibo de WhatsApp titulaba siempre
///   «Mensualidad» aunque el concepto fuera Semana o
///   Quincena — contradicción dentro de la misma tarjeta.
/// - C8-01/C8-02: dos catálogos de iconos declarados
///   «únicos» (AppIconos con 1 solo uso e IconosCasa con
///   21) y un comentario que daba por cerrada la
///   separación de `science_rounded` sin estarlo.
/// - C9-01: la decisión 136-16 (teléfono por cualquier
///   tramo) quedaba cortada en la puerta de
///   `negocio.buscarClientes` (≥4 dígitos) mientras la
///   vía de localdb acepta ≥3: un tramo de 3 dígitos
///   nunca llegaba a la vía de teléfono.
/// - C10-01: el comentario «Elimina definitivamente…»
///   documentaba a `_congelar()` en la ficha.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('C2-02 · la sesión expirada de fotos dispara el '
      'cierre de sesión', () {
    test('subirFotoCola llama a _sesionVencida() en su rama '
        'SessionExpired', () {
      final s = _src('lib/sync.dart');
      final i = s.indexOf('Future<ResultadoSubidaFoto> subirFotoCola');
      expect(i, greaterThanOrEqualTo(0));
      final j = s.indexOf('on SessionExpired', i);
      expect(j, greaterThan(i));
      // Re-fijado (suite 1.39): la ventana pasa de 400 a
      // 900 — GS-03 (pata 4, carril de sync adjudicado)
      // documentó la rama con el estado propio
      // «sesionExpirada» y el comentario empujó la llamada
      // a _sesionVencida() fuera de los 400 caracteres; la
      // llamada y su invariante siguen intactos.
      final rama = s.substring(j, j + 900);
      expect(rama, contains('_sesionVencida();'),
          reason: 'sin la llamada, la foto quema intento '
              'como un fallo de red con la sesión muerta');
    });

    test('la guarda de fotos de incidencias trata la '
        'SessionExpired aparte y la documenta', () {
      final s = _src('lib/sync.dart');
      final i = s.indexOf('_subirFotosIncidenciasConGuarda() async');
      expect(i, greaterThanOrEqualTo(0));
      final cuerpo = s.substring(i, i + 900);
      expect(cuerpo, contains('on SessionExpired'),
          reason: 'el catch genérico se la tragaba sin '
              'cerrar la sesión');
      expect(cuerpo, contains('_sesionVencida();'));
    });
  });

  group('C7-01 · el recibo titula su concepto real', () {
    testWidgets('un cobro semanal no se titula Mensualidad',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TarjetaWaRecibo(
              cliente: 'Ana Barbara Duran',
              concepto: 'Semanal',
              metodo: 'Efectivo',
              fechaIso: '2026-11-17',
              total: 600,
              pagadoHastaIso: '2026-11-24',
            ),
          ),
        ),
      );
      expect(find.text('Semanal'), findsOneWidget);
      expect(find.text('Mensualidad'), findsNothing);
      expect(find.text('PAGADO'), findsOneWidget);
    });
  });

  group('C8 · un solo catálogo de iconos', () {
    test('C8-01: AppIconos jubilado; su único uso pide el '
        'token de IconosCasa', () {
      expect(_src('lib/ui/diseno.dart').contains('class AppIconos'),
          isFalse);
      final b = _src('lib/ui/bandeja_whatsapp.dart');
      expect(b.contains('AppIconos'), isFalse);
      expect(b.contains('IconosCasa.error'), isTrue);
    });

    test('C8-02: fuera la afirmación falsa sobre '
        'science_rounded y el resto queda nombrado', () {
      final s = _src('lib/ui/diseno.dart');
      expect(s.contains('ya no comparten'), isFalse,
          reason: 'Tienda, Servicios, Botes y Pomos siguen '
              'compartiendo el glifo: es el resto nombrado '
              'de 136-277, no un cierre');
      expect(s.contains('136-277'), isTrue,
          reason: 'el resto de la fila queda escrito en el '
              'catálogo vivo, no dado por cerrado');
    });
  });

  group('C9-01 · la puerta de teléfono es ≥3 en negocio',
      () {
    test('buscarClientes acepta tramos de 3 dígitos', () {
      final s = _src('lib/negocio.dart');
      expect(s.contains(r"RegExp(r'^\d{3,}$')"), isTrue);
      expect(s.contains(r"RegExp(r'^\d{4,}$')"), isFalse);
    });

    group('comportamiento', () {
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

      test('un tramo de 3 dígitos encuentra al cliente por '
          'su teléfono', () async {
        await LocalDb.instance.upsertMirror('clientes', 8, {
          'id': 8,
          'nombre': 'Cliente Tramo',
          'telefono': '58191577',
          'estado': 'activo',
        }, 1);
        final r = await buscarClientes('157');
        expect(r.map((c) => c['id']), contains(8),
            reason: '136-16 manda «cualquier tramo»: con la '
                'puerta en 4, el tramo de 3 nunca llegaba a '
                'la vía de teléfono');
      });
    });
  });

  group('C10-01 · el comentario de eliminar ya no '
      'documenta a _congelar', () {
    test('la cabecera de _congelar habla de congelar', () {
      final s = _src('lib/ui/ficha.dart');
      final i = s.indexOf('Future<void> _congelar()');
      expect(i, greaterThanOrEqualTo(0));
      final antes = s.substring(i - 900, i);
      expect(antes.contains('Elimina definitivamente'), isFalse);
      expect(antes.contains('Congelar/descongelar'), isTrue);
    });
  });
}
