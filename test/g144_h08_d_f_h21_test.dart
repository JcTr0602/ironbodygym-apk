// test/g144_h08_d_f_h21_test.dart (Gestion)
// GESTIÓN 1.44 · paquete del actualizador:
//  H-08 · guardarEstado renueva el sello actualizadoEn
//         en CADA escritura (antes quedaba congelado en
//         la primera).
//  §D   · la oferta parsea `notes` del manifiesto (el
//         servidor ya las emitía) y al quedar la release
//         en `lista` quedan guardadas para el «Qué hay
//         de nuevo».
//  §F   · instalar() tiene vuelo único: el segundo
//         toque no corre una segunda instalación.
//  H-21 · el formateador de tamaños por magnitud ya no
//         pinta «0,0 MB» para un parche de 7,7 KB.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizacion_textos.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

class PuenteDoble implements PuenteActualizador {
  int versionInstalada = 105;
  final List<String> instaladas = [];

  @override
  Future<InfoApk?> infoInstalada() async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: versionInstalada,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 106,
      certificadoSha256: 'cert-bueno');

  @override
  Future<bool> puedeInstalarPaquetes() async => true;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => 1 << 40;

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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late List<int> bytesApk;
  late String shaApk;
  late PuenteDoble puente;
  late FuenteDoble fuente;
  late TelemetriaActualizacion telemetria;

  OfertaActualizacion ofertaDe({String? notes}) => OfertaActualizacion(
        releaseId: 'rel-144',
        version: '1.44.0',
        versionCode: 106,
        tamanoBytes: bytesApk.length,
        sha256: shaApk,
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
        notes: notes,
      );

  ActualizadorControlador controlador() => ActualizadorControlador(
        fuente: fuente,
        puente: puente,
        telemetria: telemetria,
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async {
            return http.StreamedResponse(
              Stream.value(bytesApk),
              200,
              contentLength: bytesApk.length,
            );
          }),
        ),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('act_144_');
    bytesApk = List<int>.generate(5000, (i) => (i * 7) % 251);
    shaApk = sha256.convert(bytesApk).toString();
    puente = PuenteDoble();
    fuente = FuenteDoble(ofertaDe());
    telemetria = TelemetriaActualizacion(
      directorioRaiz: tmp,
      hashInstalacion:
          TelemetriaActualizacion.hashDeInstalacion('inst-144'),
    );
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('H-21 · tamaños por magnitud', () {
    test('un parche de 7,7 KB ya no es «0,0 MB»', () {
      expect(textoTamanoActualizacion(512), '512 B');
      expect(textoTamanoActualizacion(5705), '5,7 KB');
      expect(textoTamanoActualizacion(7700), '7,7 KB');
      expect(textoTamanoActualizacion(112 * 1024 * 1024), '112,0 MB');
    });
  });

  group('H-08 · el sello de frescura se renueva', () {
    test('guardarEstado pisa un actualizadoEn viejo', () async {
      final a = ActualizacionesRaiz.almacenEn(tmp, 'rel-144');
      await a.asegurar();
      final viejo = EstadoDescarga.deOferta(ofertaDe())
          .copyWith(actualizadoEn: DateTime.utc(2020, 1, 1));
      await a.guardarEstado(viejo);
      final leido = await a.leerEstado();
      expect(leido!.actualizadoEn, isNotNull);
      expect(leido.actualizadoEn!.year, greaterThan(2020),
          reason: 'el sello quedó congelado en la primera '
              'escritura (H-08)');
    });
  });

  group('§D · notas de la release', () {
    test('fromJson parsea notes de la raíz del manifiesto', () {
      final o = OfertaActualizacion.fromJson({
        'release_id': 'rel-144',
        'version': '1.44.0',
        'version_code': 106,
        'tamano_bytes': 5000,
        'sha256': shaApk,
        'notes': '• Una mejora\n• Otra mejora',
      });
      expect(o, isNotNull);
      expect(o!.notes, '• Una mejora\n• Otra mejora');
    });

    test('al quedar en lista, las notas quedan guardadas '
        'para el «Qué hay de nuevo»', () async {
      fuente = FuenteDoble(
          ofertaDe(notes: '• Una mejora\n• Otra mejora'));
      final c = controlador();
      await c.refrescar();
      final lista = await c.descargarOReanudar();
      expect(lista?.fase, FaseDescarga.lista);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('notas_release_1.44.0'),
          '• Una mejora\n• Otra mejora');
    });
  });

  group('§F · vuelo único de Instalar', () {
    test('el segundo toque no corre otra instalación', () async {
      final c = controlador();
      await c.refrescar();
      final lista = await c.descargarOReanudar();
      expect(lista?.fase, FaseDescarga.lista);
      fuente.remoto = EstadoReleaseRemoto.activa;
      final f1 = c.instalar();
      final r2 = await c.instalar();
      final r1 = await f1;
      expect(r1, ResultadoInstalacion.instaladorAbierto);
      expect(r2, ResultadoInstalacion.noLista,
          reason: 'el segundo toque entró en la '
              'instalación en curso (§F)');
      expect(puente.instaladas, hasLength(1));
    });
  });
}
