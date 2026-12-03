// test/gest_act_r2_manifiesto_test.dart (Gestion)
// PORTE 1.43: espejo del act_r2 de Clientes SIN el
// grupo InstallationId — Gestion no tiene esa pieza
// (su installation_id lo mantiene el puente push
// nativo, lib/push_staff.dart).
// ACTUALIZADOR R2 (diseño §5.3/§5.4): parser tolerante
// del manifiesto `actualizacion` + installation_id
// persistente. Contrato: ausente/corrupto → sin oferta
// (null), nunca una excepción; la oferta válida conserva
// identidad, tamaño, hash y la URL con su caducidad.
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _cert =
    'b5c48c7f00000000000000000000000000000000000000000000000000000000';

Map<String, dynamic> manifiestoValido() => {
      'release_id': 'rel-0001',
      'version': '1.1.0',
      'version_code': 43,
      'tamano_bytes': 133169152,
      'sha256': _sha,
      'obligatoriedad': 'recomendada',
      'descarga': {
        'url': 'https://r2.example.com/clientes/43/x.apk?sig=1',
        'expira_en': '2026-12-01T00:00:00.000Z',
        'etag': '"etag-1"',
      },
    };

void main() {
  group('OfertaActualizacion.fromJson', () {
    test('manifiesto completo del diseño parsea entero', () {
      final o = OfertaActualizacion.fromJson(manifiestoValido());
      expect(o, isNotNull);
      expect(o!.releaseId, 'rel-0001');
      expect(o.version, '1.1.0');
      expect(o.versionCode, 43);
      expect(o.tamanoBytes, 133169152);
      expect(o.sha256, _sha);
      expect(o.esObligatoria, isFalse);
      expect(o.urlDescarga, startsWith('https://'));
      expect(o.etag, '"etag-1"');
      expect(o.urlVivaEn(DateTime.utc(2026, 11, 30)), isTrue);
      expect(o.urlVivaEn(DateTime.utc(2026, 12, 2)), isFalse);
    });

    test('ausente o con forma inesperada → null, sin lanzar', () {
      expect(OfertaActualizacion.fromJson(null), isNull);
      expect(OfertaActualizacion.fromJson('texto'), isNull);
      expect(OfertaActualizacion.fromJson(42), isNull);
      expect(OfertaActualizacion.fromJson(const []), isNull);
    });

    test('obligatorios corruptos invalidan SOLO la oferta', () {
      for (final corrupto in [
        {...manifiestoValido(), 'release_id': ''},
        {...manifiestoValido(), 'release_id': null},
        {...manifiestoValido(), 'version_code': 0},
        {...manifiestoValido(), 'version_code': -3},
        {...manifiestoValido(), 'version_code': 'x'},
        {...manifiestoValido(), 'tamano_bytes': 0},
        {...manifiestoValido(), 'tamano_bytes': 'mucho'},
        {...manifiestoValido(), 'sha256': 'zz'},
        {...manifiestoValido(), 'sha256': _sha.substring(0, 63)},
        {...manifiestoValido(), 'sha256': null},
      ]) {
        expect(OfertaActualizacion.fromJson(corrupto), isNull,
            reason: '$corrupto');
      }
    });

    test('campos desconocidos se ignoran; el resto manda', () {
      final o = OfertaActualizacion.fromJson({
        ...manifiestoValido(),
        'campo_futuro': {'lo': 'que sea'},
        'otro': 123,
      });
      expect(o, isNotNull);
      expect(o!.versionCode, 43);
    });

    test('obligatoria bajo la mínima se reconoce', () {
      final o = OfertaActualizacion.fromJson(
          {...manifiestoValido(), 'obligatoriedad': 'obligatoria'});
      expect(o!.esObligatoria, isTrue);
      final m = OfertaActualizacion.fromJson(
          {...manifiestoValido(), 'obligatoriedad': 'minima'});
      expect(m!.esObligatoria, isTrue);
    });

    test('URL no-HTTPS no nace: la oferta vive, sin URL', () {
      final j = manifiestoValido();
      (j['descarga'] as Map)['url'] = 'http://inseguro/x.apk';
      final o = OfertaActualizacion.fromJson(j);
      expect(o, isNotNull);
      expect(o!.urlDescarga, isNull);
      expect(o.urlVivaEn(DateTime.utc(2026, 11, 30)), isFalse);
    });

    test('sin bloque descarga: oferta válida sin URL', () {
      final j = manifiestoValido()..remove('descarga');
      final o = OfertaActualizacion.fromJson(j);
      expect(o, isNotNull);
      expect(o!.urlDescarga, isNull);
      expect(o.etag, isNull);
    });

    test('opcionales: paquete, certificado y estado_release', () {
      final o = OfertaActualizacion.fromJson({
        ...manifiestoValido(),
        'paquete': 'com.ironbodygym.ironbody_gym',
        'certificado_sha256': _cert.toUpperCase(),
        'estado_release': 'revocada',
      });
      expect(o!.paquete, 'com.ironbodygym.ironbody_gym');
      expect(o.certificadoSha256, _cert);
      expect(o.estadoRelease, EstadoReleaseRemoto.revocada);
    });

    test('certificado corrupto se descarta, no tumba la oferta', () {
      final o = OfertaActualizacion.fromJson(
          {...manifiestoValido(), 'certificado_sha256': 'no-es-hash'});
      expect(o, isNotNull);
      expect(o!.certificadoSha256, isNull);
      expect(o.estadoRelease, EstadoReleaseRemoto.desconocido);
    });

    test('toJson → fromJson conserva la oferta (caché)', () {
      final o = OfertaActualizacion.fromJson(manifiestoValido())!;
      final copia = OfertaActualizacion.fromJson(o.toJson());
      expect(copia, isNotNull);
      expect(copia!.releaseId, o.releaseId);
      expect(copia.versionCode, o.versionCode);
      expect(copia.sha256, o.sha256);
      expect(copia.urlDescarga, o.urlDescarga);
      expect(copia.etag, o.etag);
    });

    test('conUrl renueva la credencial sin tocar la identidad', () {
      final o = OfertaActualizacion.fromJson(manifiestoValido())!;
      final r = o.conUrl('https://r2.example.com/nueva?sig=2',
          expiraEn: DateTime.utc(2027, 1, 1));
      expect(r.releaseId, o.releaseId);
      expect(r.sha256, o.sha256);
      expect(r.urlDescarga, contains('nueva'));
      expect(r.urlVivaEn(DateTime.utc(2026, 12, 15)), isTrue);
    });
  });

}
