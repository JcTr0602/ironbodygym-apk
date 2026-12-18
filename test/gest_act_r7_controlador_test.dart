// test/gest_act_r7_controlador_test.dart (Gestion)
// PORTE 1.43: espejo del de Clientes SIN los casos de
// la guarda de entreno (adaptacion 3 de la espec:
// Gestion no tiene esa guarda ni la sonda).
// ACTUALIZADOR (diseño §5.4/§5.5/§5.8/§5.9): el
// controlador del receptor con el descargador y el
// verificador REALES y dobles en las costuras (fuente y
// puente nativo). Prueba las guardas que no se negocian:
// revocación, observada, sin permiso, sin espacio y
// verificación fallida.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

class PuenteDoble implements PuenteActualizador {
  int versionInstalada = 41;
  String certificado = 'cert-bueno';
  bool permiso = true;
  int? espacio = 1 << 40;
  final List<String> instaladas = [];

  @override
  Future<InfoApk?> infoInstalada() async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: versionInstalada,
      certificadoSha256: certificado);

  @override
  Future<InfoApk?> infoApk(String ruta) async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 43,
      certificadoSha256: certificado);

  @override
  Future<bool> puedeInstalarPaquetes() async => permiso;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => espacio;

  @override
  Future<bool> instalarApk(String ruta) async {
    instaladas.add(ruta);
    return true;
  }

  @override
  Future<String> tipoRed() async => 'wifi';
}

class FuenteDoble implements FuenteActualizacion {
  FuenteDoble(this.oferta);
  OfertaActualizacion? oferta;
  EstadoReleaseRemoto remoto = EstadoReleaseRemoto.desconocido;

  @override
  Future<OfertaActualizacion?> ofertaVigente() async => oferta;

  @override
  Future<OfertaActualizacion?> renovarUrl(
          OfertaActualizacion pedida) async =>
      oferta;

  @override
  Future<EstadoReleaseRemoto> estadoRemoto(String releaseId) async =>
      remoto;
}

void main() {
  late Directory tmp;
  late List<int> bytesApk;
  late String shaApk;
  late PuenteDoble puente;
  late FuenteDoble fuente;
  late TelemetriaActualizacion telemetria;
  var peticiones = 0;

  OfertaActualizacion ofertaDe({String? sha}) => OfertaActualizacion(
        releaseId: 'rel-1',
        version: '1.0.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: sha ?? shaApk,
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
      );

  ActualizadorControlador controlador() => ActualizadorControlador(
        fuente: fuente,
        puente: puente,
        telemetria: telemetria,
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async {
            peticiones++;
            return http.StreamedResponse(
              Stream.value(bytesApk),
              200,
              contentLength: bytesApk.length,
            );
          }),
        ),
      );

  Future<EstadoDescarga?> descargarHastaLista(
      ActualizadorControlador c) async {
    await c.refrescar();
    return c.descargarOReanudar();
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('act_ctrl_');
    bytesApk = List<int>.generate(5000, (i) => (i * 7) % 251);
    shaApk = sha256.convert(bytesApk).toString();
    puente = PuenteDoble();
    fuente = FuenteDoble(ofertaDe());
    telemetria = TelemetriaActualizacion(
      directorioRaiz: tmp,
      hashInstalacion:
          TelemetriaActualizacion.hashDeInstalacion('inst-123'),
    );
    peticiones = 0;
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('flujo completo: ofrece, descarga, verifica e instala', () async {
    final c = controlador();
    final ofrecido = await c.refrescar();
    expect(ofrecido?.fase, FaseDescarga.ofrecida);

    final lista = await c.descargarOReanudar();
    expect(lista?.fase, FaseDescarga.lista);
    expect(lista?.downloadedBytes, bytesApk.length);

    // Yunque 1.43 (A-01): instalar exige el estado vivo
    // CONFIRMADO; el doble declara la release activa.
    fuente.remoto = EstadoReleaseRemoto.activa;
    final r = await c.instalar();
    expect(r, ResultadoInstalacion.instaladorAbierto);
    expect(puente.instaladas, hasLength(1));
    expect(puente.instaladas.single, endsWith('descarga.apk'));

    final tipos = (await telemetria.leerEventos())
        .map((e) => e['tipo'])
        .toList();
    expect(
        tipos,
        containsAllInOrder([
          EventoActualizacion.ofrecida,
          EventoActualizacion.descargaIniciada,
          EventoActualizacion.descargaCompletada,
          EventoActualizacion.instaladorAbierto,
        ]));
  });

  test('P-36: un byte mutado en el APK definitivo tras '
      'la verificación: instalar() se niega y descarta',
      () async {
    final c = controlador();
    final lista = await descargarHastaLista(c);
    expect(lista!.fase, FaseDescarga.lista);
    // La corrupción llega DESPUÉS de verificado, en
    // disco, con el mismo tamaño (solo la huella la ve).
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    final raf =
        await almacen.definitivo.open(mode: FileMode.writeOnly);
    await raf.setPosition(10);
    await raf.writeByte(0xAB);
    await raf.close();
    // A-01: con el estado vivo confirmado, la negativa
    // viene de la re-verificación (P-36), no de la puerta.
    fuente.remoto = EstadoReleaseRemoto.activa;
    final r = await c.instalar();
    // 1.44 (§G): la re-verificación fallida es
    // `corrupta`, no el error genérico del instalador.
    expect(r, ResultadoInstalacion.corrupta);
    expect(puente.instaladas, isEmpty,
        reason: 'un APK que ya no es el verificado no '
            'llega al instalador');
    expect(await almacen.definitivo.exists(), isFalse,
        reason: 'la carpeta se descarta: no queda un '
            'archivo instalable sin verificar');
  });

  test('revocada en el re-chequeo: no instala y descarta la carpeta',
      () async {
    final c = controlador();
    await descargarHastaLista(c);
    fuente.remoto = EstadoReleaseRemoto.revocada;
    final r = await c.instalar();
    expect(r, ResultadoInstalacion.revocada);
    expect(puente.instaladas, isEmpty);
    final almacen =
        ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    expect(await almacen.leerEstado(), isNull);
  });

  test('pausada en remoto SÍ permite instalar lo verificado', () async {
    final c = controlador();
    await descargarHastaLista(c);
    fuente.remoto = EstadoReleaseRemoto.pausada;
    expect(await c.instalar(), ResultadoInstalacion.instaladorAbierto);
  });

  test('sin permiso de instalar: sinPermiso y no abre nada', () async {
    final c = controlador();
    await descargarHastaLista(c);
    // A-01: estado vivo confirmado, para que la negativa
    // sea la del permiso y no la de la puerta remota.
    fuente.remoto = EstadoReleaseRemoto.activa;
    puente.permiso = false;
    expect(await c.instalar(), ResultadoInstalacion.sinPermiso);
    expect(puente.instaladas, isEmpty);
  });

  test('instalación observada: refrescar limpia y avisa una vez',
      () async {
    final c = controlador();
    await descargarHastaLista(c);
    puente.versionInstalada = 43;
    expect(await c.refrescar(), isNull);
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    expect(await almacen.leerEstado(), isNull);
    final tipos =
        (await telemetria.leerEventos()).map((e) => e['tipo']).toList();
    expect(tipos, contains(EventoActualizacion.instalacionObservada));
  });

  test('sin espacio no se pide ni un byte', () async {
    puente.espacio = 1024;
    final c = controlador();
    await c.refrescar();
    final r = await c.descargarOReanudar();
    expect(r?.fase, FaseDescarga.error);
    expect(r?.ultimoError, 'sin_espacio');
    expect(peticiones, 0);
  });

  test('SHA manipulado: la verificación borra el APK y lo cuenta',
      () async {
    fuente.oferta = ofertaDe(sha: sha256.convert([1, 2, 3]).toString());
    final c = controlador();
    await c.refrescar();
    final r = await c.descargarOReanudar();
    expect(r?.fase, FaseDescarga.error);
    expect(r?.ultimoError, 'verificacion_hash');
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    expect(await almacen.parcial.exists(), isFalse);
    expect(await almacen.definitivo.exists(), isFalse);
    final eventos = await telemetria.leerEventos();
    expect(
        eventos.any((e) =>
            e['tipo'] == EventoActualizacion.verificacionFallida &&
            // 1.52 (cura de telemetría): el error registrado
            // lleva el detalle del veredicto tras el nombre
            // ('hash: <detalle>'); el contrato es que el evento
            // nombra el fallo 'hash', con o sin detalle.
            (e['error'] == 'hash' ||
                e['error'].toString().startsWith('hash: '))),
        isTrue);
  });

  test('estadoPersistido NO reconcilia: no toca un parcial en curso',
      () async {
    final c = controlador();
    await c.refrescar();
    final almacen = ActualizacionesRaiz.almacenEn(tmp, 'rel-1');
    await almacen.asegurar();
    // Una pasada en curso: el archivo va por delante del
    // estado persistido (el volcado es cada ≥1 MiB).
    await almacen.parcial.writeAsBytes(List.filled(3000, 7));
    await almacen.guardarEstado(EstadoDescarga.deOferta(fuente.oferta!)
        .copyWith(downloadedBytes: 1000));
    final leido = await c.estadoPersistido();
    expect(leido?.downloadedBytes, 1000);
    expect(await almacen.parcial.length(), 3000,
        reason: 'la lectura de sondeo jamás recorta el parcial');
  });

  test('la telemetría no guarda URLs ni el installation_id en claro',
      () async {
    final c = controlador();
    await descargarHastaLista(c);
    final crudo =
        await File('${tmp.path}/eventos.json').readAsString();
    expect(crudo, isNot(contains('http')));
    expect(crudo, isNot(contains('inst-123')));
    expect(crudo,
        contains(TelemetriaActualizacion.hashDeInstalacion('inst-123')));
    // Y el JSON es una lista drenable.
    final drenados = await telemetria.drenar();
    expect(drenados, isNotEmpty);
    expect(await telemetria.leerEventos(), isEmpty);
    expect(jsonEncode(drenados), isNot(contains('example.test')));
  });
}
