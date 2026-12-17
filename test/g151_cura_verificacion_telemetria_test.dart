// test/g151_cura_verificacion_telemetria_test.dart
// CURA · incidente del parche 113 (2026-12-16/17): la
// telemetría de `verificacion_fallida` debe llevar el
// DETALLE del veredicto. En el incidente, el registro de
// eventos del banco solo guardaba el nombre del fallo
// («certificado») y las ramas del rechazo se veían
// idénticas: no se pudo adjudicar la causa desde el
// registro y hubo que reproducir el fallo paso a paso.
// Estas pruebas fijan el formato: nombre + detalle, y
// que un APK con OTRA firma sigue rechazado por el
// verificador con el detalle que lo dice (la cura del
// puente no baja la exigencia).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

void main() {
  group('errorTelemetriaVerificacion', () {
    test('con detalle: nombre y detalle, adjudicable', () {
      const v = ResultadoVerificacion.fallo(
          FalloVerificacion.certificado, 'apk sin certificado legible');
      expect(errorTelemetriaVerificacion(v),
          'certificado: apk sin certificado legible');
    });

    test('las ramas de certificado ya no se confunden', () {
      const a = ResultadoVerificacion.fallo(
          FalloVerificacion.certificado, 'apk sin certificado legible');
      const b = ResultadoVerificacion.fallo(FalloVerificacion.certificado,
          'no coincide con el del manifiesto');
      expect(errorTelemetriaVerificacion(a),
          isNot(errorTelemetriaVerificacion(b)));
    });

    test('sin detalle: solo el nombre, como antes', () {
      const v = ResultadoVerificacion.fallo(FalloVerificacion.hash);
      expect(errorTelemetriaVerificacion(v), 'hash');
    });
  });

  group('la exigencia no baja (negativo de la cura)', () {
    test('un APK con OTRA firma se rechaza y el detalle lo nombra',
        () async {
      final dir = await Directory.systemTemp.createTemp('cura113_');
      addTearDown(() => dir.delete(recursive: true));
      final archivo = File('${dir.path}/descarga.apk');
      final bytes = List<int>.generate(1024, (i) => (i * 5) % 251);
      await archivo.writeAsBytes(bytes, flush: true);
      final sha = sha256.convert(bytes).toString();

      const certCasa =
          '5fa468508615f7f90f05b3777f25577bfa8480d2b7ef8ab97e7d2329973a2994';
      const certAjena =
          '75331948356c4449667565549192e135adec3bff6d7d569719bd3f0a2274e2a7';

      final puerto = _PuertoFalso(
        apk: const InfoApk(
            paquete: kPaqueteAppGestion,
            versionCode: 113,
            certificadoSha256: certAjena),
        instalada: const InfoApk(
            paquete: kPaqueteAppGestion,
            versionCode: 112,
            certificadoSha256: certCasa),
      );
      final r = await VerificadorActualizacion(puerto: puerto).verificar(
        archivo: archivo,
        oferta: OfertaActualizacion(
          releaseId: 'rel-113',
          version: '1.51.0',
          versionCode: 113,
          tamanoBytes: bytes.length,
          sha256: sha,
          certificadoSha256: certCasa,
        ),
        versionCodeInstalado: 112,
      );
      expect(r.ok, isFalse);
      expect(r.fallo, FalloVerificacion.certificado);
      expect(errorTelemetriaVerificacion(r),
          contains('no coincide con el del manifiesto'));
    });
  });
}

class _PuertoFalso implements PuertoInfoApk {
  _PuertoFalso({this.apk, this.instalada});

  final InfoApk? apk;
  final InfoApk? instalada;

  @override
  Future<InfoApk?> infoApk(String ruta) async => apk;

  @override
  Future<InfoApk?> infoInstalada() async => instalada;
}
