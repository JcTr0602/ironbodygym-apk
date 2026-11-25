/// 1.39 · Optimización G4 (adjudicación H1, pieza final) —
/// CAZADOR de la caché en disco de fotos de progreso:
///
/// Servicio (FotosProgresoCache):
///  G4-S1 acierto de disco: lo guardado se lee sin red.
///  G4-S2 purga por lista: fuera los ausentes de ESA
///        partición.
///  G4-S3 purga acotada (nueva de la adjudicación): la
///        lista de B no borra ni una foto de A.
///  G4-S4 LRU global: sobre el tope, sale el menos usado
///        (el tocado sobrevive).
///  G4-S5 generación: una descarga que sale antes de una
///        purga no aterriza después.
///  G4-S6 logout (nueva de la adjudicación): la purga
///        total borra todo y una descarga que aterriza
///        tras ella no deja archivo.
///
/// Widget (SeccionFotosProgresoNube):
///  G4-W1 la segunda visita a la ficha sirve la foto de
///        disco sin volver a descargarla.
///  G4-W2 la ficha de B no purga la partición de A
///        (extremo a extremo por la sección real).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_progreso_cache.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

// PNG transparente de 1×1.
final _png1px = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

FotosProgresoCache get _cache => FotosProgresoCache.instance;

Future<Directory> _dirTemporal() =>
    Directory.systemTemp.createTemp('g4_test_');

File _archivoDe(Directory base, int clienteId, String fotoId) =>
    File('${base.path}/fotos_progreso_cache/$clienteId/$fotoId');

Future<bool> _esperarArchivo(File f, {bool existe = true}) async {
  for (var i = 0; i < 100; i++) {
    if (await f.exists() == existe) return true;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return await f.exists() == existe;
}

void main() {
  late Directory base;

  setUp(() async {
    base = await _dirTemporal();
    _cache.dirBasePruebas = base;
    _cache.maxBytesPruebas = null;
  });

  tearDown(() async {
    _cache.dirBasePruebas = null;
    _cache.maxBytesPruebas = null;
    try {
      await base.delete(recursive: true);
    } catch (_) {}
  });

  test('G4-S1 · acierto de disco: lo guardado se lee', () async {
    final gen = _cache.capturarGeneracion(101);
    final ok = await _cache.guardarSiVigente(
        101, 'foto-a', _png1px, gen);
    expect(ok, isTrue);
    expect(await _archivoDe(base, 101, 'foto-a').exists(), isTrue);
    final leido = await _cache.leer(101, 'foto-a');
    expect(leido, _png1px);
    expect(await _cache.leer(101, 'no-esta'), isNull);
    expect(await _cache.leer(999, 'foto-a'), isNull,
        reason: 'la partición es por cliente: en la de otro '
            'no está');
  });

  test('G4-S2 · purga por lista: fuera los ausentes', () async {
    for (final id in ['f1', 'f2', 'f3']) {
      final g = _cache.capturarGeneracion(102);
      await _cache.guardarSiVigente(102, id, _png1px, g);
    }
    await _cache.purgarSegunLista(102, ['f1', 'f3']);
    expect(await _archivoDe(base, 102, 'f1').exists(), isTrue);
    expect(await _archivoDe(base, 102, 'f2').exists(), isFalse,
        reason: 'f2 ya no está en la lista del servidor');
    expect(await _archivoDe(base, 102, 'f3').exists(), isTrue);
  });

  test(
      'G4-S3 · purga acotada: la lista de B no toca las '
      'fotos de A', () async {
    for (final (cli, id) in [(201, 'a1'), (201, 'a2'), (202, 'b1')]) {
      final g = _cache.capturarGeneracion(cli);
      await _cache.guardarSiVigente(cli, id, _png1px, g);
    }
    // La lista de B llega vacía de b1 (la foto se borró en
    // el servidor): solo cae b1.
    await _cache.purgarSegunLista(202, const []);
    expect(await _archivoDe(base, 202, 'b1').exists(), isFalse);
    expect(await _archivoDe(base, 201, 'a1').exists(), isTrue,
        reason: 'ninguna lista toca otra partición');
    expect(await _archivoDe(base, 201, 'a2').exists(), isTrue);
  });

  test('G4-S4 · LRU global: sale el menos usado', () async {
    _cache.maxBytesPruebas = _png1px.length * 2 + 10;
    Future<void> guardar(int cli, String id) async {
      final g = _cache.capturarGeneracion(cli);
      await _cache.guardarSiVigente(cli, id, _png1px, g);
    }

    await guardar(301, 'vieja');
    await guardar(302, 'media');
    // Tocar 'vieja' la hace la más reciente.
    await _cache.leer(301, 'vieja');
    await guardar(303, 'nueva');
    expect(await _archivoDe(base, 302, 'media').exists(), isFalse,
        reason: 'la expulsada es la de acceso más antiguo, '
            'aunque sea de otra partición (LRU global)');
    expect(await _archivoDe(base, 301, 'vieja').exists(), isTrue);
    expect(await _archivoDe(base, 303, 'nueva').exists(), isTrue);
  });

  test(
      'G4-S5 · generación: la descarga vieja no aterriza '
      'tras la purga', () async {
    final genSalida = _cache.capturarGeneracion(401);
    await _cache.purgarSegunLista(401, const []);
    final ok = await _cache.guardarSiVigente(
        401, 'fantasma', _png1px, genSalida);
    expect(ok, isFalse,
        reason: 'la purga subió la generación: el temporal '
            'se descarta');
    expect(await _archivoDe(base, 401, 'fantasma').exists(),
        isFalse);
  });

  test(
      'G4-S6 · logout: purga total y nada aterriza tras '
      'ella', () async {
    final g = _cache.capturarGeneracion(501);
    await _cache.guardarSiVigente(501, 'f1', _png1px, g);
    expect(await _archivoDe(base, 501, 'f1').exists(), isTrue);
    // Una descarga sale JUSTO antes del cierre de sesión.
    final genEnVuelo = _cache.capturarGeneracion(501);
    await _cache.limpiarTodo();
    expect(
        await Directory('${base.path}/fotos_progreso_cache')
            .exists(),
        isFalse,
        reason: 'la purga total borra el directorio entero');
    final ok = await _cache.guardarSiVigente(
        501, 'tardia', _png1px, genEnVuelo);
    expect(ok, isFalse,
        reason: 'la generación subió en el logout: la '
            'descarga tardía no deja archivo');
    expect(await _archivoDe(base, 501, 'tardia').exists(),
        isFalse);
  });

  /// Monta la sección DENTRO de runAsync: sus futuros
  /// (lista, disco, descarga) nacen en la zona real y el
  /// IO de la caché avanza con tiempo real. Fuera, bajo el
  /// reloj falso de testWidgets, la cadena se congela y
  /// la descarga ni arranca.
  Future<void> montar(WidgetTester tester, Widget w) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(w);
      await Future<void>.delayed(
          const Duration(milliseconds: 400));
      await tester.pump();
    });
    await tester.pump();
  }

  testWidgets(
      'G4-W1 · la segunda visita sirve de disco sin '
      're-descargar', (tester) async {
    var descargas = 0;
    Future<Uint8List?> descargar(String id) async {
      descargas++;
      return _png1px;
    }

    Widget seccion(Key key) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeccionFotosProgresoNube(
                key: key,
                clienteId: 601,
                cargarFotos: () async => const [
                  {'id': 'w1', 'fecha': '2026-11-01'},
                ],
                descargarFoto: descargar,
              ),
            ),
          ),
        );

    await montar(tester, seccion(const Key('primera')));
    // Toda aserción sobre disco va en runAsync (en el
    // cuerpo del test, un await de IO real no vuelve
    // nunca bajo el reloj falso) y DESPUÉS de dar tiempo
    // real a que la cadena lista→disco→descarga corra.
    await tester.runAsync(() async {
      expect(
          await _esperarArchivo(_archivoDe(base, 601, 'w1')),
          isTrue,
          reason: 'los bytes aterrizan en la partición');
    });
    expect(descargas, 1, reason: 'la primera visita baja la foto');

    // Segunda visita: State nuevo (RAM vacía), mismo disco.
    await montar(tester, seccion(const Key('segunda')));
    await tester.runAsync(() async {
      await Future<void>.delayed(
          const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(descargas, 1,
        reason: 'la segunda visita NO vuelve a la red: la '
            'foto sale de la caché en disco');
    expect(find.text('01/11/2026'), findsOneWidget);
  });

  testWidgets(
      'G4-W2 · la ficha de B no purga la partición de A',
      (tester) async {
    Widget seccion(int clienteId, String fotoId) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeccionFotosProgresoNube(
                key: Key('c$clienteId'),
                clienteId: clienteId,
                cargarFotos: () async => [
                  {'id': fotoId, 'fecha': '2026-11-01'},
                ],
                descargarFoto: (_) async => _png1px,
              ),
            ),
          ),
        );

    await montar(tester, seccion(701, 'de-a'));
    await tester.runAsync(() async {
      expect(
          await _esperarArchivo(_archivoDe(base, 701, 'de-a')),
          isTrue);
    });

    // Se abre la ficha de B: su lista carga con éxito y su
    // purga corre — solo sobre SU partición.
    await montar(tester, seccion(702, 'de-b'));
    await tester.runAsync(() async {
      expect(
          await _esperarArchivo(_archivoDe(base, 702, 'de-b')),
          isTrue);
      // Margen para que una purga mal acotada hubiera
      // tenido tiempo de borrar lo de A.
      await Future<void>.delayed(
          const Duration(milliseconds: 150));
      expect(await _archivoDe(base, 701, 'de-a').exists(),
          isTrue,
          reason: 'la purga de la lista de B jamás toca la '
              'partición de A');
    });
  });
}
