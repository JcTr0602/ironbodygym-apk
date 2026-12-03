// test/gest_act_r5_verificacion_test.dart (Gestion)
// PORTE 1.43: espejo del de Clientes con el paquete
// de Gestion (kPaqueteAppGestion).
// ACTUALIZADOR R5 (diseño §5.6/§9.2): nada se ofrece
// para instalar sin pasar tamaño, SHA-256, paquete,
// versión y certificado. Las pruebas de manipulación
// (un byte cambiado, otro paquete, otra firma) tienen
// que RECHAZAR: son el corazón de esta pieza.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

const _certCasa =
    'b5c48c7f11111111111111111111111111111111111111111111111111111111';
const _certAjena =
    '9999999999999999999999999999999999999999999999999999999999999999';

class PuertoFalso implements PuertoInfoApk {
  PuertoFalso({this.apk, this.instalada});

  InfoApk? apk;
  InfoApk? instalada;

  @override
  Future<InfoApk?> infoApk(String ruta) async => apk;

  @override
  Future<InfoApk?> infoInstalada() async => instalada;
}

void main() {
  late Directory dir;
  late File archivo;
  late List<int> bytes;
  late String shaReal;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('act_r5_');
    archivo = File('${dir.path}/descarga.apk.part');
    bytes = List<int>.generate(2048, (i) => (i * 7) % 253);
    await archivo.writeAsBytes(bytes, flush: true);
    shaReal = sha256.convert(bytes).toString();
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  OfertaActualizacion oferta({
    String? sha,
    int? tamano,
    int versionCode = 43,
    String? cert,
    bool conCert = true,
  }) {
    return OfertaActualizacion(
      releaseId: 'rel-1',
      version: '1.1.0',
      versionCode: versionCode,
      tamanoBytes: tamano ?? bytes.length,
      sha256: sha ?? shaReal,
      certificadoSha256: conCert ? (cert ?? _certCasa) : null,
    );
  }

  InfoApk apkBueno() => const InfoApk(
        paquete: kPaqueteAppGestion,
        versionCode: 43,
        certificadoSha256: _certCasa,
      );

  VerificadorActualizacion verificador(PuertoFalso p) =>
      VerificadorActualizacion(puerto: p);

  test('APK íntegro y bien firmado: pasa las cinco puertas', () async {
    final v = verificador(PuertoFalso(
      apk: apkBueno(),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 41,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.ok, isTrue);
  });

  test('UN BYTE cambiado (mismo tamaño): el hash lo rechaza', () async {
    final manipulado = [...bytes];
    manipulado[100] = (manipulado[100] + 1) % 256;
    await archivo.writeAsBytes(manipulado, flush: true);
    final v = verificador(PuertoFalso(apk: apkBueno()));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.ok, isFalse);
    expect(r.fallo, FalloVerificacion.hash);
  });

  test('tamaño distinto del manifiesto: rechazado antes del hash',
      () async {
    final v = verificador(PuertoFalso(apk: apkBueno()));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(tamano: bytes.length + 1),
        versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.tamano);
  });

  test('APK de OTRO paquete: rechazado', () async {
    final v = verificador(PuertoFalso(
      apk: const InfoApk(
          paquete: 'com.otra.app',
          versionCode: 43,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.paquete);
  });

  test('APK con OTRA firma (contra el manifiesto): rechazado', () async {
    final v = verificador(PuertoFalso(
      apk: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 43,
          certificadoSha256: _certAjena),
    ));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.certificado);
  });

  test('sin cert en el manifiesto, el ancla es la app instalada: '
      'otra firma se rechaza igual', () async {
    final v = verificador(PuertoFalso(
      apk: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 43,
          certificadoSha256: _certAjena),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 41,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(conCert: false),
        versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.certificado);
  });

  test('sin ninguna ancla de certificado: falla cerrado', () async {
    final v = verificador(PuertoFalso(
      apk: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 43,
          certificadoSha256: _certCasa),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion, versionCode: 41),
    ));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(conCert: false),
        versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.certificado);
  });

  test('versionCode igual al instalado: rechazado (no es '
      'actualización)', () async {
    final v = verificador(PuertoFalso(apk: apkBueno()));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 43);
    expect(r.fallo, FalloVerificacion.version);
  });

  test('versionCode del APK distinto del de la release: rechazado',
      () async {
    final v = verificador(PuertoFalso(
      apk: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 44,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.version);
  });

  test('APK ilegible para el puente: rechazado', () async {
    final v = verificador(PuertoFalso(apk: null));
    final r = await v.verificar(
        archivo: archivo, oferta: oferta(), versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.ilegible);
  });

  test('P-09: manifiesto con el SHA-256 en MAYÚSCULAS '
      'verifica igual (ambos lados normalizados)', () async {
    final v = verificador(PuertoFalso(
      apk: apkBueno(),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 41,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(sha: shaReal.toUpperCase()),
        versionCodeInstalado: 41);
    expect(r.ok, isTrue);
  });

  test('P-09: manifiesto con el certificado en '
      'MAYÚSCULAS verifica igual', () async {
    final v = verificador(PuertoFalso(
      apk: apkBueno(),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 41,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(cert: _certCasa.toUpperCase()),
        versionCodeInstalado: 41);
    expect(r.ok, isTrue);
  });

  test('P-09: la normalización no abre la puerta: un '
      'certificado AJENO en mayúsculas sigue rechazado',
      () async {
    final v = verificador(PuertoFalso(
      apk: apkBueno(),
      instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 41,
          certificadoSha256: _certCasa),
    ));
    final r = await v.verificar(
        archivo: archivo,
        oferta: oferta(cert: _certAjena.toUpperCase()),
        versionCodeInstalado: 41);
    expect(r.fallo, FalloVerificacion.certificado);
  });
}
