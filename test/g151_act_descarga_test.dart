// test/g151_act_descarga_test.dart (Gestión 1.51)
// PORTE ACT: pieza 9 de GymCuba 0.6.3, adaptada a la
// descarga de Gestión (la parte de identidad fresca de
// la fuente ya la cubre en Gestión el descarte con
// sinTramoParche de F1F-10; aquí van las dos patas que
// faltaban):
// · M1A-D2-04: el renovador que LANZA no tumba la
//   pasada — el desenlace es el de «sin renovación».
// · El 404 de una URL firmada renueva como el 401/403
//   (A4A-34 solo cubría 401/403; el 404 caía al error
//   http genérico sin reintento en la misma pasada).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

final contenido = List<int>.generate(1000, (i) => i % 251);

OfertaActualizacion oferta({
  String url = 'https://r2.test/aplicacion.apk',
  bool caducada = false,
}) {
  return OfertaActualizacion(
    releaseId: 'rel-1',
    version: '1.1.0',
    versionCode: 43,
    tamanoBytes: contenido.length,
    sha256: _sha,
    etag: '"e1"',
    urlDescarga: url,
    urlExpiraEn: caducada
        ? DateTime.now().toUtc().subtract(const Duration(hours: 1))
        : DateTime.now().toUtc().add(const Duration(hours: 1)),
  );
}

void main() {
  late Directory raiz;

  setUp(() async {
    raiz = await Directory.systemTemp.createTemp('g151_descarga_');
  });

  tearDown(() async {
    if (await raiz.exists()) await raiz.delete(recursive: true);
  });

  Future<AlmacenActualizacion> almacen() async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    await a.guardarEstado(EstadoDescarga.deOferta(oferta())
        .copyWith(fase: FaseDescarga.pausada));
    return a;
  }

  test('el renovador que lanza no tumba la pasada: '
      'renovacionFallida tipada', () async {
    final a = await almacen();
    final d = DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async =>
            http.StreamedResponse(Stream.value(contenido), 200)));
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(caducada: true),
      renovarUrl: (o) async => throw StateError('socket caído'),
    );
    expect(r.error, ClaseErrorDescarga.renovacionFallida);
    expect(r.completa, isFalse);
  });

  test('404 con la URL creída viva: renueva y completa en '
      'la misma pasada', () async {
    final a = await almacen();
    final fresca = oferta(url: 'https://r2.test/nueva.apk');
    var peticiones = 0;
    final d = DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async {
      peticiones++;
      if (req.url.toString().endsWith('aplicacion.apk')) {
        return http.StreamedResponse(const Stream.empty(), 404);
      }
      return http.StreamedResponse(
        Stream.fromIterable([contenido]),
        200,
        headers: {'etag': '"e1"'},
      );
    }));
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: (o) async => fresca,
    );
    expect(r.completa, isTrue,
        reason: 'el 404 renueva y la pasada se salva');
    expect(peticiones, 2);
    expect(await a.parcial.readAsBytes(), contenido);
  });

  test('404 sin renovación posible: urlCaducada, no http '
      'genérico', () async {
    final a = await almacen();
    final d = DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async =>
            http.StreamedResponse(const Stream.empty(), 404)));
    final r = await d.descargar(
      almacen: a,
      estado: (await a.leerEstado())!,
      oferta: oferta(),
      renovarUrl: (o) async => null,
    );
    expect(r.error, ClaseErrorDescarga.urlCaducada);
  });
}
