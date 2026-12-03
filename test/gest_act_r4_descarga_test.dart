// test/gest_act_r4_descarga_test.dart (Gestion)
// PORTE 1.43: espejo del de Clientes, sin cambios de fondo.
// ACTUALIZADOR R4 (diseño §5.5): el descargador por
// rangos reanuda sin reiniciar, no anexa un 200, no
// instala parciales y clasifica los errores para la UX.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// El «APK» de juguete: 1000 bytes reconocibles.
final contenido = List<int>.generate(1000, (i) => i % 251);

OfertaActualizacion oferta({String url = 'https://r2.test/aplicacion.apk'}) {
  return OfertaActualizacion(
    releaseId: 'rel-1',
    version: '1.1.0',
    versionCode: 43,
    tamanoBytes: contenido.length,
    sha256: _sha,
    etag: '"e1"',
    urlDescarga: url,
    urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
  );
}

Future<OfertaActualizacion?> sinRenovar(OfertaActualizacion o) async => null;
Future<OfertaActualizacion?> renuevaMisma(OfertaActualizacion o) async => o;

/// Servidor de juguete que honra Range como R2.
http.Client servidorRangos({List<String>? rangosVistos}) {
  return MockClient.streaming((request, body) async {
    final rango = request.headers['range'];
    rangosVistos?.add(rango ?? '(sin rango)');
    var desde = 0;
    if (rango != null) {
      desde = int.parse(rango.replaceAll(RegExp(r'[^0-9]'), ''));
    }
    final resto = contenido.sublist(desde);
    return http.StreamedResponse(
      Stream.fromIterable([resto]),
      rango == null ? 200 : 206,
      headers: {
        if (rango != null)
          'content-range':
              'bytes $desde-${contenido.length - 1}/${contenido.length}',
        'etag': '"e1"',
      },
    );
  });
}

void main() {
  late Directory raiz;

  setUp(() async {
    raiz = await Directory.systemTemp.createTemp('act_r4_');
  });

  tearDown(() async {
    if (await raiz.exists()) await raiz.delete(recursive: true);
  });

  Future<AlmacenActualizacion> almacenConParcial(int bytes) async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    if (bytes > 0) {
      await a.parcial
          .writeAsBytes(contenido.sublist(0, bytes), flush: true);
    }
    await a.guardarEstado(EstadoDescarga.deOferta(oferta())
        .copyWith(downloadedBytes: bytes, fase: FaseDescarga.pausada));
    return a;
  }

  test('descarga nueva (200) completa y el archivo es exacto', () async {
    final a = await almacenConParcial(0);
    final d = DescargadorActualizacion(cliente: servidorRangos());
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.completa, isTrue);
    expect(await a.parcial.readAsBytes(), contenido);
    final est = await a.leerEstado();
    expect(est!.fase, FaseDescarga.verificando);
    expect(est.downloadedBytes, contenido.length);
  });

  test('reanuda con Range desde el offset y solo pide el resto',
      () async {
    final a = await almacenConParcial(400);
    final rangos = <String>[];
    final d =
        DescargadorActualizacion(cliente: servidorRangos(rangosVistos: rangos));
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.completa, isTrue);
    expect(rangos, ['bytes=400-']);
    expect(await a.parcial.readAsBytes(), contenido);
  });

  test('un 200 a una petición con rango NO anexa: reinicia de cero',
      () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        Stream.fromIterable([contenido]),
        200,
        headers: {'etag': '"e1"'},
      );
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.completa, isTrue);
    expect(await a.parcial.readAsBytes(), contenido,
        reason: 'el archivo es el contenido entero, no parcial+entero');
  });

  test('P-37: EOF limpio a mitad del resto: pausa por '
      'CORTE, no del usuario, con el progreso a salvo',
      () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        // El rango se honra en la cabecera, pero el
        // flujo entrega 200 de los 600 que faltan y
        // cierra limpio: un corte, no una pausa.
        Stream.fromIterable([contenido.sublist(400, 600)]),
        206,
        headers: {
          'content-range':
              'bytes 400-${contenido.length - 1}/${contenido.length}',
          'etag': '"e1"',
        },
      );
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.pausa, MotivoPausaDescarga.corte);
    expect(r.descargados, 600);
    final est = await a.leerEstado();
    expect(est!.fase, FaseDescarga.pausada);
    expect(est.downloadedBytes, 600);
  });

  test('P-37: reinicio por 200 sin espacio para el '
      'TOTAL: sinEspacio y el parcial queda intacto',
      () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        Stream.fromIterable([contenido]),
        200,
        headers: {'etag': '"e1"'},
      );
    });
    final d = DescargadorActualizacion(
      cliente: cliente,
      // 800 libres: bastan para el tramo que faltaba
      // (600, lo que la puerta inicial validó) pero NO
      // para el APK entero (1000) que el reinicio por
      // 200 va a escribir: ahí vive el hueco de P-37.
      sondaEspacioLibreBytes: (_) async => 800,
    );
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.sinEspacio);
    expect(await a.parcial.readAsBytes(), contenido.sublist(0, 400),
        reason: 'sin truncar: el parcial sigue reanudable');
    final est = await a.leerEstado();
    expect(est!.downloadedBytes, 400);
  });

  test('P-37: reinicio por 200 CON espacio para el '
      'total: reinicia y completa', () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        Stream.fromIterable([contenido]),
        200,
        headers: {'etag': '"e1"'},
      );
    });
    final d = DescargadorActualizacion(
      cliente: cliente,
      sondaEspacioLibreBytes: (_) async => 5000,
    );
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.completa, isTrue);
    expect(await a.parcial.readAsBytes(), contenido);
  });

  test('416 con parcial incompleto: se descarta y se clasifica',
      () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(const Stream.empty(), 416);
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.rangoInvalido);
    expect(await a.directorio.exists(), isFalse,
        reason: 'el parcial inválido se descarta entero');
  });

  test('ETag distinto en la respuesta: parcial descartado', () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        Stream.fromIterable([contenido.sublist(400)]),
        206,
        headers: {
          'content-range': 'bytes 400-999/1000',
          'etag': '"OTRO"',
        },
      );
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.etagCambiado);
    expect(await a.directorio.exists(), isFalse);
  });

  test('403 = URL caducada: el parcial se conserva', () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(const Stream.empty(), 403);
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.urlCaducada);
    expect(await a.parcial.length(), 400);
    final est = await a.leerEstado();
    expect(est!.downloadedBytes, 400);
    expect(est.intentos, 1);
  });

  test('Content-Range que no casa con el offset: nada se anexa',
      () async {
    final a = await almacenConParcial(400);
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(
        Stream.fromIterable([contenido.sublist(500)]),
        206,
        headers: {'content-range': 'bytes 500-999/1000', 'etag': '"e1"'},
      );
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.rangoInvalido);
    expect(await a.parcial.length(), 400);
  });

  test('URL caducada en la oferta: se renueva antes de pedir bytes',
      () async {
    final a = await almacenConParcial(0);
    final vencida = OfertaActualizacion(
      releaseId: 'rel-1',
      versionCode: 43,
      tamanoBytes: contenido.length,
      sha256: _sha,
      etag: '"e1"',
      urlDescarga: 'https://r2.test/vieja',
      urlExpiraEn: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
    );
    var renovaciones = 0;
    final d = DescargadorActualizacion(cliente: servidorRangos());
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: vencida,
      renovarUrl: (o) async {
        renovaciones++;
        return oferta();
      },
    );
    expect(renovaciones, 1);
    expect(r.completa, isTrue);
  });

  test('sin renovación posible: renovacionFallida y ni una petición',
      () async {
    final a = await almacenConParcial(0);
    var peticiones = 0;
    final cliente = MockClient.streaming((request, body) async {
      peticiones++;
      return http.StreamedResponse(const Stream.empty(), 200);
    });
    final sinUrl = OfertaActualizacion(
      releaseId: 'rel-1',
      versionCode: 43,
      tamanoBytes: contenido.length,
      sha256: _sha,
      etag: '"e1"',
    );
    final d = DescargadorActualizacion(cliente: cliente);
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: sinUrl,
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.renovacionFallida);
    expect(peticiones, 0);
  });

  test('pausa entre bloques: el progreso queda y la reanudación '
      'termina', () async {
    final a = await almacenConParcial(0);
    Stream<List<int>> lento() async* {
      for (var i = 0; i < contenido.length; i += 100) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        yield contenido.sublist(i, i + 100);
      }
    }

    final cliente = MockClient.streaming((request, body) async {
      final rango = request.headers['range'];
      if (rango == null) {
        return http.StreamedResponse(lento(), 200,
            headers: {'etag': '"e1"'});
      }
      final desde = int.parse(rango.replaceAll(RegExp(r'[^0-9]'), ''));
      return http.StreamedResponse(
        Stream.fromIterable([contenido.sublist(desde)]),
        206,
        headers: {
          'content-range': 'bytes $desde-999/1000',
          'etag': '"e1"',
        },
      );
    });
    final d = DescargadorActualizacion(cliente: cliente);
    final primera = d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    // El botón «Pausar» de la UX llama a pedirPausa
    // entre bloques: aquí se pide cuando ya hay bytes
    // reales en disco (la pausa se honra antes del
    // SIGUIENTE bloque, no a mitad de uno).
    Future<int> bytesEnDisco() async =>
        (await a.parcial.exists()) ? await a.parcial.length() : 0;
    for (var i = 0; i < 300 && (await bytesEnDisco()) < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    d.pedirPausa();
    final r1 = await primera;
    expect(r1.pausada, isTrue);
    final parcial = await a.parcial.length();
    expect(parcial, lessThan(contenido.length));
    expect(parcial, greaterThan(0));

    final r2 = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r2.completa, isTrue);
    expect(await a.parcial.readAsBytes(), contenido);
  });

  test('conexión colgada (sin bytes): timeout de inactividad y '
      'progreso a salvo', () async {
    final a = await almacenConParcial(0);
    final controlador = StreamController<List<int>>();
    controlador.add(contenido.sublist(0, 300));
    final cliente = MockClient.streaming((request, body) async {
      return http.StreamedResponse(controlador.stream, 200,
          headers: {'etag': '"e1"'});
    });
    final d = DescargadorActualizacion(
      cliente: cliente,
      timeoutInactividad: const Duration(milliseconds: 150),
    );
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.error, ClaseErrorDescarga.timeoutInactividad);
    expect(await a.parcial.length(), 300);
    final est = await a.leerEstado();
    expect(est!.downloadedBytes, 300);
    await controlador.close();
  });

  test('red muda antes de las cabeceras: la pasada NO se '
      'cuelga — timeout de inactividad registrado', () async {
    final a = await almacenConParcial(400);
    // El servidor acepta la conexión y nunca responde:
    // el futuro de send() jamás se completa (la red se
    // quedó muda antes de las cabeceras).
    final cliente = MockClient.streaming((request, body) {
      return Completer<http.StreamedResponse>().future;
    });
    final d = DescargadorActualizacion(
      cliente: cliente,
      timeoutInactividad: const Duration(milliseconds: 150),
    );
    final cronometro = Stopwatch()..start();
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    cronometro.stop();
    expect(cronometro.elapsed, lessThan(const Duration(seconds: 10)),
        reason: 'la pasada termina dentro del timeout, no colgada');
    expect(r.error, ClaseErrorDescarga.timeoutInactividad);
    expect(r.detalle, 'sin_cabeceras');
    // El parcial queda intacto y el error registrado en
    // el estado, por el mismo camino que el timeout del
    // cuerpo: fase error, intentos +1, ultimoError.
    expect(await a.parcial.length(), 400);
    final est = await a.leerEstado();
    expect(est!.fase, FaseDescarga.error);
    expect(est.intentos, 1);
    expect(est.ultimoError, contains('timeoutInactividad'));
    expect(est.downloadedBytes, 400);
  });

  test('solo Wi-Fi sin Wi-Fi: pausa sin pedir ni un byte', () async {
    final a = await almacenConParcial(0);
    var peticiones = 0;
    final cliente = MockClient.streaming((request, body) async {
      peticiones++;
      return http.StreamedResponse(const Stream.empty(), 200);
    });
    final d = DescargadorActualizacion(
      cliente: cliente,
      sondaWifi: () async => false,
    );
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: sinRenovar,
    );
    expect(r.pausa, MotivoPausaDescarga.wifi);
    expect(peticiones, 0);
  });

  test('parsearContentRange acepta la forma exacta y rechaza el resto',
      () {
    expect(parsearContentRange('bytes 400-999/1000'),
        (inicio: 400, total: 1000));
    expect(parsearContentRange('bytes */1000'), isNull);
    expect(parsearContentRange('bytes 400-999/*'), isNull);
    expect(parsearContentRange(null), isNull);
    expect(parsearContentRange('basura'), isNull);
  });
}
