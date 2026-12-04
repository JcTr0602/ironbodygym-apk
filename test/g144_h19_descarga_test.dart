// test/g144_h19_descarga_test.dart (Gestion)
// GESTIÓN 1.44 · H-19 (auditoría de actualizaciones,
// porte del Paso 0 del motor de referencia):
//  a) los ETag se comparan en forma CANÓNICA — el
//     header de R2 trae comillas y el manifiesto no, y
//     ese dialecto declaraba «objeto cambiado» y
//     descartaba parciales sanos;
//  b) el descarte de una respuesta NO lee su cuerpo:
//     un cuerpo que nunca manda EOF ya no cuelga la
//     pasada fuera de todo timeout;
//  c) Cancelar y el aborto del vigilante aterrizan EN
//     EL ACTO con la red muda — en cabeceras y en el
//     cuerpo — sin esperar al timeout de 45 s.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

String shaDe(List<int> bytes) => sha256.convert(bytes).toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late List<int> bytesApk;
  late List<int> bytesOrigen;
  late List<int> bytesParche;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('act_h19_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
    bytesParche = List<int>.generate(1024, (i) => (i * 11) % 239);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  OfertaActualizacion oferta() {
    return OfertaActualizacion(
      releaseId: 'rel-h19',
      version: '1.44.0',
      versionCode: 106,
      tamanoBytes: bytesApk.length,
      sha256: shaDe(bytesApk),
      urlDescarga: 'https://example.test/app.apk',
      urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
      certificadoSha256: 'cert-bueno',
      etag: 'abcdef0123',
      parche: ParcheOferta(
        desdeVersionCode: 105,
        desdeTamanoBytes: bytesOrigen.length,
        desdeSha256: shaDe(bytesOrigen),
        tamanoBytes: bytesParche.length,
        sha256: shaDe(bytesParche),
        urlDescarga: 'https://example.test/parche.bsdiff',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        etag: 'etag-parche-h19',
      ),
    );
  }

  Future<({AlmacenActualizacion a, EstadoDescarga e})> almacenCon(
      OfertaActualizacion o) async {
    final a = ActualizacionesRaiz.almacenEn(tmp, o.releaseId);
    await a.asegurar();
    await a.guardarEstado(EstadoDescarga.deOferta(o));
    return (a: a, e: (await a.leerEstado())!);
  }

  group('H-19 · ETag canónico', () {
    test('normalizarEtag quita W/, comillas y caso', () {
      expect(normalizarEtag('"ABC"'), 'abc');
      expect(normalizarEtag('W/"AbC"'), 'abc');
      expect(normalizarEtag(' abc '), 'abc');
      expect(normalizarEtag(null), isNull);
      expect(normalizarEtag(''), isNull);
      expect(normalizarEtag('""'), isNull);
      expect(etagsCoinciden('"ABC"', 'abc'), isTrue);
      expect(etagsCoinciden('abc', 'abd'), isFalse);
      expect(etagsCoinciden(null, 'abc'), isFalse);
    });

    test('el header CON comillas no descarta el parcial', () async {
      final o = oferta();
      final (:a, :e) = await almacenCon(o);
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          Stream.fromIterable([bytesParche]),
          200,
          // R2 devuelve el ETag entre comillas: el
          // dialecto NO es un cambio de objeto.
          headers: {'etag': '"ETAG-PARCHE-H19"'},
        );
      });
      final d = DescargadorActualizacion(cliente: cliente);
      final r = await d.descargarParche(
        almacen: a,
        estado: e,
        oferta: o,
        renovarUrl: (x) async => x,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
      );
      expect(r.error, isNull,
          reason: 'un ETag con comillas descartó un '
              'parcial sano (H-19)');
      expect(r.completa, isTrue);
    });

    test('coincideCon acepta el ETag guardado con comillas', () async {
      final o = oferta();
      final e = EstadoDescarga.deOferta(o)
          .copyWith(objectEtag: '"ABCDEF0123"');
      expect(e.coincideCon(o), isTrue);
    });
  });

  group('H-19 · descarte sin leer el cuerpo', () {
    test('un 200 con ETag distinto y cuerpo que NUNCA '
        'termina se descarta en el acto', () async {
      final o = oferta();
      final (:a, :e) = await almacenCon(o);
      final cuerpoQueNoTermina = StreamController<List<int>>();
      addTearDown(() => cuerpoQueNoTermina.close());
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          cuerpoQueNoTermina.stream,
          200,
          headers: {'etag': 'otro-etag-distinto'},
        );
      });
      final d = DescargadorActualizacion(cliente: cliente);
      final r = await d
          .descargarParche(
            almacen: a,
            estado: e,
            oferta: o,
            renovarUrl: (x) async => x,
            bytesDestinoScratch: bytesApk.length,
            margenEspacioBytes: 1024,
          )
          .timeout(const Duration(seconds: 5),
              onTimeout: () => throw StateError(
                  'la pasada se colgó descartando el cuerpo'));
      expect(r.error, ClaseErrorDescarga.etagCambiado);
      expect(r.descargados, 0);
    });
  });

  group('H-19 · Cancelar/abortar en red muda', () {
    test('Cancelar durante las CABECERAS mudas aterriza '
        'en el acto', () async {
      final o = oferta();
      final (:a, :e) = await almacenCon(o);
      final envioQueNuncaResponde = Completer<http.StreamedResponse>();
      final cliente = MockClient.streaming(
          (req, body) => envioQueNuncaResponde.future);
      final d = DescargadorActualizacion(cliente: cliente);
      final pasada = d.descargarParche(
        almacen: a,
        estado: e,
        oferta: o,
        renovarUrl: (x) async => x,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      d.pedirCancelacion();
      final r = await pasada.timeout(const Duration(seconds: 5),
          onTimeout: () => throw StateError(
              'Cancelar no aterrizó en cabeceras mudas'));
      expect(r.cancelada, isTrue);
      final tras = await a.leerEstado();
      expect(tras!.fase, FaseDescarga.ofrecida);
    });

    test('Cancelar con el CUERPO mudo aterriza en el '
        'acto y conserva el parcial', () async {
      final o = oferta();
      final (:a, :e) = await almacenCon(o);
      final cuerpo = StreamController<List<int>>();
      addTearDown(() => cuerpo.close());
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          cuerpo.stream,
          200,
          headers: {'etag': 'etag-parche-h19'},
        );
      });
      final d = DescargadorActualizacion(cliente: cliente);
      final pasada = d.descargarParche(
        almacen: a,
        estado: e,
        oferta: o,
        renovarUrl: (x) async => x,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      cuerpo.add(bytesParche.sublist(0, 256));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      d.pedirCancelacion();
      final r = await pasada.timeout(const Duration(seconds: 5),
          onTimeout: () => throw StateError(
              'Cancelar no aterrizó con el cuerpo mudo'));
      expect(r.cancelada, isTrue);
      expect(r.descargados, 256);
    });

    test('abortarPasada (zombi) cierra la pasada muda '
        'con timeoutInactividad zombi_cuerpo', () async {
      final o = oferta();
      final (:a, :e) = await almacenCon(o);
      final cuerpo = StreamController<List<int>>();
      addTearDown(() => cuerpo.close());
      final cliente = MockClient.streaming((req, body) async {
        return http.StreamedResponse(
          cuerpo.stream,
          200,
          headers: {'etag': 'etag-parche-h19'},
        );
      });
      final d = DescargadorActualizacion(cliente: cliente);
      final pasada = d.descargarParche(
        almacen: a,
        estado: e,
        oferta: o,
        renovarUrl: (x) async => x,
        bytesDestinoScratch: bytesApk.length,
        margenEspacioBytes: 1024,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      d.abortarPasada();
      final r = await pasada.timeout(const Duration(seconds: 5),
          onTimeout: () =>
              throw StateError('el aborto no aterrizó'));
      expect(r.error, ClaseErrorDescarga.timeoutInactividad);
      expect(r.detalle, 'zombi_cuerpo');
      final tras = await a.leerEstado();
      expect(tras!.fase, FaseDescarga.error);
    });
  });
}
