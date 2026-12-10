// test/g148_f1f_motor_test.dart (Gestion 1.48)
// Familia E-F1F-S6 (motor §6): pruebas dirigidas de las
// piezas F1F-01, F1F-02, F1F-10 (sello) y F1F-13 (ancla).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizacion_textos.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/version_aviso.dart';

const _sha = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _certCasa =
    'b5c48c7f11111111111111111111111111111111111111111111111111111111';

OfertaActualizacion _oferta({int parcheBytes = 7700, String? notes}) {
  return OfertaActualizacion(
    releaseId: 'rel-148',
    version: '1.48.0',
    versionCode: 148,
    tamanoBytes: 90 * 1024 * 1024,
    sha256: _sha,
    urlDescarga: 'https://example.com/app.apk',
    notes: notes ?? 'Novedades de la 1.48',
    parche: ParcheOferta(
      desdeVersionCode: 147,
      desdeTamanoBytes: 89 * 1024 * 1024,
      desdeSha256: _sha,
      tamanoBytes: parcheBytes,
      sha256: _sha,
      urlDescarga: 'https://example.com/p.bsdiff',
    ),
  );
}

void main() {
  group('F1F-01 · las notes sobreviven a la renovación', () {
    test('conUrl conserva notes', () {
      final r = _oferta().conUrl('https://example.com/nueva.apk');
      expect(r.notes, 'Novedades de la 1.48');
      expect(r.urlDescarga, 'https://example.com/nueva.apk');
    });

    test('conUrlsRenovadas (ambas URLs) conserva notes', () {
      final r = _oferta().conUrlsRenovadas(
        url: 'https://example.com/nueva.apk',
        urlParche: 'https://example.com/nuevo.bsdiff',
      );
      expect(r.notes, 'Novedades de la 1.48');
      expect(r.parche?.urlDescarga, 'https://example.com/nuevo.bsdiff');
    });

    test('conUrlsRenovadas (solo parche) conserva notes', () {
      final r = _oferta().conUrlsRenovadas(
        urlParche: 'https://example.com/nuevo.bsdiff',
      );
      expect(r.notes, 'Novedades de la 1.48');
    });
  });

  group('F1F-02 · tamaño ligero por magnitud', () {
    const veredicto = VeredictoVersionGestion(
      estado: 'recomendada',
      instalada: '1.47.0',
      ultima: '1.48.0',
    );

    test('banda: un parche de 7.700 B se pinta en KB, no «0,0 MB»', () {
      final t = textoBandaActualizacion(veredicto, _oferta(), ligera: true);
      expect(t, contains('7,7 KB'));
      expect(t, isNot(contains('0,0 MB')));
    });

    test('cuerpo y botón usan la misma magnitud', () {
      final c = cuerpoVentanaActualizacion(veredicto, _oferta(), ligera: true);
      expect(c, contains('solo bajas 7,7 KB'));
      expect(c, isNot(contains('bajas 0,0 MB')));
      final b = etiquetaBotonVentanaActualizacion(_oferta(), ligera: true);
      expect(b, contains('7,7 KB'));
    });
  });

  group('F1F-10 · guardarEstado devuelve el estado sellado', () {
    test('el devuelto trae actualizadoEn y coincide con disco', () async {
      final dir = await Directory.systemTemp.createTemp('f1f10_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final almacen = ActualizacionesRaiz.almacenEn(dir, 'rel-148');
      final estado = EstadoDescarga.deOferta(_oferta());
      expect(estado.actualizadoEn, isNull);
      final sellado = await almacen.guardarEstado(estado);
      expect(sellado.actualizadoEn, isNotNull);
      final enDisco = await almacen.leerEstado();
      expect(enDisco?.actualizadoEn, sellado.actualizadoEn);
    });
  });

  group('F1F-13 · certificado vacío de la instalada no es ancla', () {
    test('sin cert de manifiesto y cert instalada «» → fallo sin ancla',
        () async {
      final dir = await Directory.systemTemp.createTemp('f1f13_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final bytes = List<int>.generate(1024, (i) => i % 251);
      final archivo = File('${dir.path}/app.apk');
      await archivo.writeAsBytes(bytes, flush: true);
      final sha = sha256.convert(bytes).toString();
      final oferta = OfertaActualizacion(
        releaseId: 'rel-148',
        version: '1.48.0',
        versionCode: 148,
        tamanoBytes: bytes.length,
        sha256: sha,
        // Sin certificado en el manifiesto.
      );
      final puerto = _PuertoFalso(
        apk: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 148,
          certificadoSha256: _certCasa,
        ),
        instalada: const InfoApk(
          paquete: kPaqueteAppGestion,
          versionCode: 147,
          certificadoSha256: '', // vacío: NO es ancla
        ),
      );
      final v = VerificadorActualizacion(puerto: puerto);
      final r = await v.verificar(
        archivo: archivo,
        oferta: oferta,
        versionCodeInstalado: 147,
      );
      expect(r.ok, isFalse);
      expect(r.fallo, FalloVerificacion.certificado);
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
