// test/gest_act_r3_estado_test.dart (Gestion)
// PORTE 1.43: espejo del de Clientes, sin cambios de fondo.
// ACTUALIZADOR R3 (diseño §5.5): el estado de la
// descarga sobrevive a la muerte de la app; el archivo
// manda sobre los bytes que existen; un parcial nunca
// se promueve sin pasar por el verificador.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

OfertaActualizacion oferta({String id = 'rel-1', String? etag = '"e1"'}) {
  return OfertaActualizacion(
    releaseId: id,
    version: '1.1.0',
    versionCode: 43,
    tamanoBytes: 1000,
    sha256: _sha,
    etag: etag,
  );
}

void main() {
  late Directory raiz;

  setUp(() async {
    raiz = await Directory.systemTemp.createTemp('act_r3_');
  });

  tearDown(() async {
    if (await raiz.exists()) await raiz.delete(recursive: true);
  });

  test('el estado se guarda y se relee idéntico en otra instancia '
      '(muerte de la app)', () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    final estado = EstadoDescarga.deOferta(oferta())
        .copyWith(downloadedBytes: 400, fase: FaseDescarga.pausada);
    await a.guardarEstado(estado);

    final b = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    final leido = await b.leerEstado();
    expect(leido, isNotNull);
    expect(leido!.releaseId, 'rel-1');
    expect(leido.downloadedBytes, 400);
    expect(leido.fase, FaseDescarga.pausada);
    expect(leido.sha256, _sha);
    expect(leido.objectEtag, '"e1"');
    // La escritura atómica no deja el temporal detrás.
    final nombres = await raiz
        .list(recursive: true)
        .map((e) => e.path.split('/').last)
        .toList();
    expect(nombres.where((n) => n.endsWith('.tmp')), isEmpty);
  });

  test('reconciliar: archivo más largo que el estado se trunca '
      'a lo persistido', () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    await a.parcial.writeAsBytes(List<int>.filled(700, 7), flush: true);
    final estado = EstadoDescarga.deOferta(oferta())
        .copyWith(downloadedBytes: 400, fase: FaseDescarga.descargando);
    await a.guardarEstado(estado);

    final corregido = await a.reconciliar(estado);
    expect(corregido.downloadedBytes, 400);
    expect(await a.parcial.length(), 400);
  });

  test('reconciliar: archivo más corto baja el estado a la verdad',
      () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    await a.parcial.writeAsBytes(List<int>.filled(150, 3), flush: true);
    final estado = EstadoDescarga.deOferta(oferta())
        .copyWith(downloadedBytes: 400, fase: FaseDescarga.descargando);
    await a.guardarEstado(estado);

    final corregido = await a.reconciliar(estado);
    expect(corregido.downloadedBytes, 150);
    final releido = await a.leerEstado();
    expect(releido!.downloadedBytes, 150,
        reason: 'la corrección queda persistida');
  });

  test('reconciliar sin parcial: los bytes son cero', () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    final estado = EstadoDescarga.deOferta(oferta())
        .copyWith(downloadedBytes: 400, fase: FaseDescarga.descargando);
    await a.guardarEstado(estado);
    final corregido = await a.reconciliar(estado);
    expect(corregido.downloadedBytes, 0);
  });

  test('coincideCon: otro hash u otro ETag invalidan el parcial',
      () {
    final estado = EstadoDescarga.deOferta(oferta());
    expect(estado.coincideCon(oferta()), isTrue);
    expect(
        estado.coincideCon(const OfertaActualizacion(
            releaseId: 'rel-1',
            versionCode: 43,
            tamanoBytes: 1000,
            sha256:
                'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb')),
        isFalse);
    expect(estado.coincideCon(oferta(etag: '"otro"')), isFalse);
    expect(estado.coincideCon(oferta(id: 'rel-2')), isFalse);
  });

  test('promover mueve el parcial a definitivo; descartar borra todo',
      () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    await a.parcial.writeAsBytes(List<int>.filled(10, 1), flush: true);
    await a.promoverADefinitivo();
    expect(await a.parcial.exists(), isFalse);
    expect(await a.definitivo.exists(), isTrue);
    await a.descartar();
    expect(await a.directorio.exists(), isFalse);
  });

  test('descartarOtras conserva solo la release aplicable', () async {
    for (final id in ['rel-1', 'rel-2', 'rel-3']) {
      final a = ActualizacionesRaiz.almacenEn(raiz, id);
      await a.guardarEstado(EstadoDescarga.deOferta(oferta(id: id)));
    }
    await ActualizacionesRaiz.descartarOtras(raiz, 'rel-2');
    final quedan = await ActualizacionesRaiz.releasesEnDisco(raiz);
    expect(quedan, ['rel-2']);
  });

  test('estado ilegible en disco → null, nunca una excepción',
      () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, 'rel-1');
    await a.asegurar();
    final f = File('${a.directorio.path}/estado.json');
    await f.writeAsString(jsonEncode({'basura': true}));
    expect(await a.leerEstado(), isNull);
    await f.writeAsString('no es json');
    expect(await a.leerEstado(), isNull);
  });

  test('un release_id hostil no escapa de la raíz', () async {
    final a = ActualizacionesRaiz.almacenEn(raiz, '../../etc/pwn');
    expect(a.directorio.path.startsWith(raiz.path), isTrue);
    expect(a.directorio.path.contains('..'), isFalse);
  });
}
