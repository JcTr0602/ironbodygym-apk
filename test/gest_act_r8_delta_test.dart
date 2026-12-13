// test/gest_act_r8_delta_test.dart (Gestion)
// PORTE 1.43: espejo del act_r8 de Clientes con las
// adaptaciones de la espec — sin sonda de entreno y
// la fuente remota contra las RPC staff (D5) en vez
// de la EF de clientes.
// ACTUALIZADOR DELTA (1.3, diseño final §2/§3): la vía
// ligera entera con dobles en las costuras — parser del
// bloque parche, predicado único, máquina de estados
// del tramo, guardas de la decisión de vía en su orden,
// pre-validación del APK propio, caída según la red,
// reconciliación de la muerte aplicando y la regresión
// N-02 (salir y volver a mitad de descarga). La vía
// completa queda probada por contraste en act_r2…r7.
import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizacion_textos.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

String shaDe(List<int> bytes) => sha256.convert(bytes).toString();

class PuenteDoble implements PuenteActualizador {
  int versionInstalada = 41;
  String certificado = 'cert-bueno';
  int? espacio = 1 << 40;
  String red = 'wifi';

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
  Future<bool> puedeInstalarPaquetes() async => true;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => espacio;

  @override
  Future<bool> instalarApk(String ruta) async => true;

  @override
  Future<String> tipoRed() async => red;
}

/// El doble del aplicador nativo: «reconstruye»
/// escribiendo los bytes destino que el test le da y
/// reporta el estado que el test le dicta.
class PuenteDeltaDoble implements PuenteDelta {
  PuenteDeltaDoble(this.rutaOrigen);

  final String rutaOrigen;
  bool splits = false;
  bool sinRuta = false;
  List<int> bytesReconstruidos = const [];
  String estadoReportado = 'terminada';
  bool arranca = true;
  int aplicaciones = 0;

  @override
  Future<RutaApkInstalada?> rutaApkInstalada() async {
    if (sinRuta) return null;
    return RutaApkInstalada(ruta: rutaOrigen, haySplits: splits);
  }

  @override
  Future<bool> aplicarParche({
    required String rutaOrigen,
    required String rutaParche,
    required String rutaDestino,
    required int tamanoDestinoBytes,
  }) async {
    aplicaciones++;
    if (!arranca) return false;
    if (estadoReportado == 'terminada') {
      await File(rutaDestino).writeAsBytes(bytesReconstruidos);
    }
    return true;
  }

  @override
  Future<ProgresoAplicacion> progresoAplicacion() async =>
      ProgresoAplicacion(
        estado: estadoReportado,
        porcentaje: estadoReportado == 'terminada' ? 1 : 0.5,
      );

  @override
  Future<void> cancelarAplicacion() async {}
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
  late List<int> bytesApk; // el APK destino (la «1.1»)
  late List<int> bytesOrigen; // el APK instalado (la «1.0»)
  late List<int> bytesParche;
  late PuenteDoble puente;
  late PuenteDeltaDoble delta;
  late FuenteDoble fuente;
  late TelemetriaActualizacion telemetria;
  late File archivoOrigen;

  OfertaActualizacion ofertaDe({
    bool conParche = true,
    int? desdeCode,
    int? parcheBytes,
    String? parcheSha,
    String? desdeSha,
    int? desdeTamano,
  }) {
    return OfertaActualizacion(
      releaseId: 'rel-1',
      version: '1.1.0',
      versionCode: 43,
      tamanoBytes: bytesApk.length,
      sha256: shaDe(bytesApk),
      urlDescarga: 'https://example.test/app.apk',
      urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
      certificadoSha256: 'cert-bueno',
      parche: !conParche
          ? null
          : ParcheOferta(
              desdeVersionCode: desdeCode ?? 41,
              desdeTamanoBytes: desdeTamano ?? bytesOrigen.length,
              desdeSha256: desdeSha ?? shaDe(bytesOrigen),
              tamanoBytes: parcheBytes ?? bytesParche.length,
              sha256: parcheSha ?? shaDe(bytesParche),
              urlDescarga: 'https://example.test/parche.bsdiff',
              urlExpiraEn:
                  DateTime.now().add(const Duration(hours: 1)),
              etag: 'etag-parche-1',
            ),
    );
  }

  ActualizadorControlador controlador({
    Map<String, List<int>>? rutas,
    Future<http.StreamedResponse> Function(
            http.BaseRequest, Stream<List<int>>?)?
        responder,
  }) {
    final mapa = rutas ??
        {
          'https://example.test/app.apk': bytesApk,
          'https://example.test/parche.bsdiff': bytesParche,
        };
    return ActualizadorControlador(
      fuente: fuente,
      puente: puente,
      puenteDelta: delta,
      telemetria: telemetria,
      raiz: () async => tmp,
      crearDescargador: () => DescargadorActualizacion(
        cliente: MockClient.streaming((req, body) async {
          if (responder != null) return responder(req, body);
          final datos = mapa[req.url.toString()] ?? const <int>[];
          return http.StreamedResponse(
            Stream.value(datos),
            200,
            contentLength: datos.length,
          );
        }),
      ),
    );
  }

  AlmacenActualizacion almacen() =>
      ActualizacionesRaiz.almacenEn(tmp, 'rel-1');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('act_r8_');
    bytesApk = List<int>.generate(4096, (i) => (i * 7) % 251);
    bytesOrigen = List<int>.generate(3900, (i) => (i * 3) % 241);
    bytesParche = List<int>.generate(300, (i) => (i * 11) % 233);
    archivoOrigen = File('${tmp.path}/instalada.apk');
    await archivoOrigen.writeAsBytes(bytesOrigen);
    puente = PuenteDoble();
    delta = PuenteDeltaDoble(archivoOrigen.path);
    delta.bytesReconstruidos = bytesApk;
    fuente = FuenteDoble(ofertaDe());
    telemetria = TelemetriaActualizacion(
      directorioRaiz: tmp,
      hashInstalacion: 'hash-test',
      ahora: () => DateTime.utc(2026, 12, 2),
    );
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('parser del bloque parche', () {
    test('bloque válido parsea entero', () {
      final o = ofertaDe();
      final j = o.toJson();
      final p = OfertaActualizacion.fromJson(j)!.parche;
      expect(p, isNotNull);
      expect(p!.desdeVersionCode, 41);
      expect(p.tamanoBytes, bytesParche.length);
      expect(p.sha256, shaDe(bytesParche));
      expect(p.urlDescarga, 'https://example.test/parche.bsdiff');
    });

    test('bloque corrupto muere solo: la oferta sigue viva', () {
      final j = ofertaDe().toJson();
      (j['parche'] as Map<String, dynamic>)['sha256'] = 'no-es-sha';
      final o = OfertaActualizacion.fromJson(j)!;
      expect(o.parche, isNull);
      expect(o.releaseId, 'rel-1');
      expect(o.tamanoBytes, bytesApk.length);
    });

    test('sin bloque, parche null y oferta intacta', () {
      final o = OfertaActualizacion.fromJson(ofertaDe(conParche: false)
          .toJson())!;
      expect(o.parche, isNull);
    });
  });

  group('predicado esLigeraDisponible', () {
    test('caso base: disponible', () {
      expect(
          esLigeraDisponible(ofertaDe(), null, versionCodeInstalado: 41),
          isTrue);
    });

    test('desde distinto del instalado: no', () {
      expect(
          esLigeraDisponible(ofertaDe(), null, versionCodeInstalado: 40),
          isFalse);
    });

    test('sobre el umbral del 75 %: no', () {
      final grande = ofertaDe(parcheBytes: bytesApk.length);
      expect(
          esLigeraDisponible(grande, null, versionCodeInstalado: 41),
          isFalse);
    });

    test('parche descartado por su SHA: no; otro SHA: sí', () {
      final base = EstadoDescarga.deOferta(ofertaDe());
      final descartado =
          base.copyWith(parcheDescartadoSha256: shaDe(bytesParche));
      expect(
          esLigeraDisponible(ofertaDe(), descartado,
              versionCodeInstalado: 41),
          isFalse);
      final otro = base.copyWith(parcheDescartadoSha256: 'a' * 64);
      expect(
          esLigeraDisponible(ofertaDe(), otro, versionCodeInstalado: 41),
          isTrue);
    });

    test('motivo de dispositivo registrado: no', () {
      final base = EstadoDescarga.deOferta(ofertaDe())
          .copyWith(motivoNoLigera: MotivoDelta.splits);
      expect(
          esLigeraDisponible(ofertaDe(), base, versionCodeInstalado: 41),
          isFalse);
    });
  });

  group('estado del tramo', () {
    test('round-trip con los campos delta', () {
      final e = EstadoDescarga.deOferta(ofertaDe()).copyWith(
        via: ViaDescarga.parche,
        parcheSha256: shaDe(bytesParche),
        parcheSizeBytes: bytesParche.length,
        parcheDownloadedBytes: 120,
        parcheEtag: 'etag-parche-1',
        intentosAplicacion: 1,
      );
      final vuelto = EstadoDescarga.fromJson(e.toJson())!;
      expect(vuelto.via, ViaDescarga.parche);
      expect(vuelto.parcheSha256, shaDe(bytesParche));
      expect(vuelto.parcheDownloadedBytes, 120);
      expect(vuelto.intentosAplicacion, 1);
      expect(vuelto.fase, e.fase);
    });

    test('JSON pre-1.3 parsea con defectos seguros', () {
      final viejo = EstadoDescarga.deOferta(ofertaDe()).toJson()
        ..remove('via')
        ..remove('parche_sha256')
        ..remove('parche_size_bytes')
        ..remove('parche_downloaded_bytes')
        ..remove('parche_etag')
        ..remove('parche_descartado_sha256')
        ..remove('intentos_aplicacion')
        ..remove('motivo_no_ligera');
      final e = EstadoDescarga.fromJson(viejo)!;
      expect(e.via, ViaDescarga.completa);
      expect(e.parcheSha256, isNull);
      expect(e.parcheDownloadedBytes, 0);
      expect(e.intentosAplicacion, 0);
      expect(e.motivoNoLigera, isNull);
    });

    test('limpiarTramoParche no toca el parcial de la completa',
        () async {
      final a = almacen();
      await a.directorio.create(recursive: true);
      await a.parcial.writeAsBytes([1, 2, 3]);
      await a.parcheParcial.writeAsBytes([9, 9]);
      await a.limpiarTramoParche();
      expect(await a.parcial.readAsBytes(), [1, 2, 3]);
      expect(await a.parcheParcial.exists(), isFalse);
    });
  });

  group('decisión de vía y flujo del parche', () {
    test('sin bloque parche: vía completa de siempre', () async {
      fuente.oferta = ofertaDe(conParche: false);
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.lista);
      expect(e?.via, ViaDescarga.completa);
    });

    test('flujo feliz: descarga del parche → parcheListo', () async {
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.parcheListo);
      expect(e?.via, ViaDescarga.parche);
      expect(e?.parcheDownloadedBytes, bytesParche.length);
      final a = almacen();
      expect(await a.parcheCompleto.exists(), isTrue);
      expect(await a.parcheCompleto.readAsBytes(), bytesParche);
      // La vía completa no se tocó: sin parcial del APK.
      expect(await a.parcial.exists(), isFalse);
    });

    test('aplicarParche feliz: lista con el definitivo verificado',
        () async {
      final c = controlador();
      await c.descargarOReanudar();
      final e = await c.aplicarParche();
      expect(e?.fase, FaseDescarga.lista);
      expect(delta.aplicaciones, 1);
      final a = almacen();
      expect(await a.definitivo.readAsBytes(), bytesApk);
      // El tramo se limpió tras promover (N-07).
      expect(await a.parcheCompleto.exists(), isFalse);
    });

    test('SHA del origen distinto: completa + motivo persistido',
        () async {
      fuente.oferta = ofertaDe(desdeSha: shaDe([1, 2, 3]));
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.lista);
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      expect(persistido?.motivoNoLigera, MotivoDelta.shaOrigen);
    });

    test('tamaño del origen distinto: completa + motivo sha_origen',
        () async {
      fuente.oferta = ofertaDe(desdeTamano: bytesOrigen.length + 5);
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      expect(persistido?.motivoNoLigera, MotivoDelta.shaOrigen);
    });

    test('splits: completa + motivo splits', () async {
      delta.splits = true;
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      expect(persistido?.motivoNoLigera, MotivoDelta.splits);
    });

    test('sin puente delta: completa, no_legible SIN persistir',
        () async {
      final c = ActualizadorControlador(
        fuente: fuente,
        puente: puente,
        telemetria: telemetria,
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async =>
              http.StreamedResponse(Stream.value(bytesApk), 200,
                  contentLength: bytesApk.length)),
        ),
      );
      final e = await c.descargarOReanudar();
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      // 1.50 (A4A-30): no_legible es TRANSITORIO — la
      // pasada cae a la completa pero el motivo NO se
      // persiste (antes cerraba la vía ligera de la
      // release entera por un tropiezo de lectura).
      expect(persistido?.motivoNoLigera, isNull);
    });

    test('desde ≠ instalado: completa sin motivo de dispositivo',
        () async {
      fuente.oferta = ofertaDe(desdeCode: 40);
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      expect(persistido?.motivoNoLigera, isNull);
    });

    test('parche descartado por SHA: completa directa', () async {
      final a = almacen();
      await a.guardarEstado(EstadoDescarga.deOferta(ofertaDe())
          .copyWith(parcheDescartadoSha256: shaDe(bytesParche)));
      final c = controlador();
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.lista);
      expect(e?.via, ViaDescarga.completa);
      expect(delta.aplicaciones, 0);
    });

    test('forzarCompleta salta la vía ligera entera', () async {
      final c = controlador();
      final e = await c.descargarOReanudar(forzarCompleta: true);
      expect(e?.fase, FaseDescarga.lista);
      expect(e?.via, ViaDescarga.completa);
    });
  });

  group('caída del parche (§2.7)', () {
    test('SHA del parche malo en Wi-Fi: descarte y completa sola',
        () async {
      // La oferta promete un parche de 4 B con la huella
      // del bueno; el servidor sirve otros 4 B enteros:
      // la huella no casa → descarte por SHA y, en Wi-Fi,
      // la completa arranca en la misma pasada (§2.7).
      fuente.oferta = ofertaDe(
          parcheBytes: 4, parcheSha: shaDe(bytesParche));
      final c = controlador(rutas: {
        'https://example.test/app.apk': bytesApk,
        'https://example.test/parche.bsdiff': [0, 0, 0, 0],
      });
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.lista);
      expect(e?.via, ViaDescarga.completa);
      final persistido = await almacen().leerEstado();
      expect(persistido?.parcheDescartadoSha256, shaDe(bytesParche));
    });

    test('SHA del parche malo en datos: pregunta, no arranca',
        () async {
      puente.red = 'datos';
      fuente.oferta = ofertaDe(
          parcheBytes: 4, parcheSha: shaDe(bytesParche));
      var peticionesApk = 0;
      final c = controlador(responder: (req, body) async {
        if (req.url.toString().contains('app.apk')) peticionesApk++;
        final datos = req.url.toString().contains('parche')
            ? [0, 0, 0, 0]
            : bytesApk;
        return http.StreamedResponse(Stream.value(datos), 200,
            contentLength: datos.length);
      });
      final e = await c.descargarOReanudar();
      expect(e?.fase, FaseDescarga.ofrecida);
      expect(e?.ultimoError, MarcaCaida.datos);
      expect(peticionesApk, 0,
          reason: 'en datos la completa NO arranca sola');
      final persistido = await almacen().leerEstado();
      expect(persistido?.parcheDescartadoSha256, shaDe(bytesParche));
    });
  });

  group('reconciliación de la muerte aplicando (N-06)', () {
    Future<void> sembrarAplicando(int intentos) async {
      final a = almacen();
      await a.directorio.create(recursive: true);
      await a.parcheCompleto.writeAsBytes(bytesParche);
      await a.reconstruido.writeAsBytes([7, 7, 7]);
      await a.guardarEstado(EstadoDescarga.deOferta(ofertaDe())
          .copyWith(
        via: ViaDescarga.parche,
        fase: FaseDescarga.aplicando,
        parcheSha256: shaDe(bytesParche),
        parcheSizeBytes: bytesParche.length,
        parcheDownloadedBytes: bytesParche.length,
        intentosAplicacion: intentos,
      ));
    }

    test('1 intento y parche íntegro: vuelve a parcheListo',
        () async {
      await sembrarAplicando(1);
      final c = controlador();
      final e = await c.refrescar();
      expect(e?.fase, FaseDescarga.parcheListo);
      final a = almacen();
      expect(await a.reconstruido.exists(), isFalse,
          reason: 'el reconstruido a medias se borra');
      expect(await a.parcheCompleto.exists(), isTrue);
    });

    test('2 intentos: descarte por SHA y completa ofrecida',
        () async {
      await sembrarAplicando(2);
      final c = controlador();
      final e = await c.refrescar();
      expect(e?.fase, FaseDescarga.ofrecida);
      expect(e?.via, ViaDescarga.completa);
      expect(e?.parcheDescartadoSha256, shaDe(bytesParche));
      expect(await almacen().parcheCompleto.exists(), isFalse);
    });
  });

  group('regresión N-02', () {
    test('refrescar a mitad de descarga no corrompe la pasada',
        () async {
      final c = controlador(responder: (req, body) async {
        // Flujo lento: la pasada sigue viva mientras la
        // «pantalla» vuelve y refresca.
        final datos = req.url.toString().contains('parche')
            ? bytesParche
            : bytesApk;
        return http.StreamedResponse(
          Stream.fromFuture(Future<List<int>>.delayed(
              const Duration(milliseconds: 400), () => datos)),
          200,
          contentLength: datos.length,
        );
      });
      final futura = c.descargarOReanudar();
      // Se espera a que la pasada haya persistido su
      // primer estado (la VM compartida no da tiempos
      // fijos): la operación sigue viva por el flujo
      // lento de 400 ms.
      for (var i = 0;
          i < 100 && await c.estadoPersistido() == null;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(c.operacionActiva, isTrue);
      final durante = await c.refrescar();
      expect(durante, isNotNull,
          reason: 'con operación activa, refrescar devuelve '
              'el estado persistido intacto');
      final e = await futura;
      expect(e?.fase, FaseDescarga.parcheListo);
    });
  });

  group('fuente remota staff (contrato D5)', () {
    FuenteActualizacionRemota remota({
      required PuertoRpcGestion rpc,
      bool sesion = true,
      List<({String nombre, Map<String, dynamic> params})>? llamadas,
    }) {
      return FuenteActualizacionRemota(
        rpc: (nombre, params) async {
          llamadas?.add((nombre: nombre, params: params));
          return rpc(nombre, params);
        },
        haySesion: () async => sesion,
        proveedorVersionCodeInstalado: () async => 41,
      );
    }

    test('renovar pide gestion_release_renovacion con '
        'release_id y desde_version_code', () async {
      final llamadas = <({String nombre, Map<String, dynamic> params})>[];
      final r = remota(
        llamadas: llamadas,
        rpc: (nombre, params) async => {
          'ok': true,
          'actualizacion': ofertaDe().toJson(),
        },
      );
      final fresca = await r.renovarUrl(ofertaDe());
      expect(fresca, isNotNull);
      expect(fresca!.parche, isNotNull);
      expect(llamadas, hasLength(1));
      expect(llamadas.single.nombre, 'gestion_release_renovacion');
      expect(llamadas.single.params['p_release_id'], 'rel-1');
      expect(llamadas.single.params['p_desde_version_code'], 41);
    });

    test('ofertaVigente pide gestion_release_manifiesto con '
        'el versionCode instalado', () async {
      final llamadas = <({String nombre, Map<String, dynamic> params})>[];
      final r = remota(
        llamadas: llamadas,
        rpc: (nombre, params) async => ofertaDe().toJson(),
      );
      final oferta = await r.ofertaVigente();
      expect(oferta, isNotNull);
      expect(oferta!.releaseId, 'rel-1');
      expect(llamadas.single.nombre, 'gestion_release_manifiesto');
      expect(llamadas.single.params['p_version_code'], 41);
    });

    test('sin sesion staff: silencio — null y ni una llamada',
        () async {
      var llamadas = 0;
      final r = remota(
        sesion: false,
        rpc: (nombre, params) async {
          llamadas++;
          return ofertaDe().toJson();
        },
      );
      expect(await r.ofertaVigente(), isNull);
      expect(await r.renovarUrl(ofertaDe()), isNull);
      expect(await r.estadoRemoto('rel-1'),
          EstadoReleaseRemoto.desconocido);
      expect(llamadas, 0);
    });

    test('ok:false o release distinta: null, sin inventar',
        () async {
      final r1 = remota(rpc: (n, p) async => {'ok': false});
      expect(await r1.renovarUrl(ofertaDe()), isNull);
      final otra = ofertaDe().toJson()..['release_id'] = 'rel-otra';
      final r2 = remota(rpc: (n, p) async => otra);
      expect(await r2.renovarUrl(ofertaDe()), isNull);
    });

    test('estadoRemoto lee el estado del manifiesto fresco '
        'de ESTA release', () async {
      final conEstado = ofertaDe().toJson()
        ..['estado_release'] = 'pausada';
      final r = remota(rpc: (n, p) async => conEstado);
      expect(await r.estadoRemoto('rel-1'),
          EstadoReleaseRemoto.pausada);
      expect(await r.estadoRemoto('rel-otra'),
          EstadoReleaseRemoto.desconocido);
    });
  });
}
