// G41-VERSIONES: lógica pura de las releases del
// actualizador en el panel «Versiones de las apps»
// (parseo, transiciones, estimación de fase, errores).

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/versiones_releases.dart';

AccesoCliente _cliente(int id, String? version) => AccesoCliente(
      clienteId: id,
      nombre: 'Cliente $id',
      telefono: '5800000$id',
      activo: true,
      intentosFallidos: 0,
      bloqueadoHasta: null,
      estaBloqueado: false,
      ultimoAccesoEn: null,
      createdAt: null,
      ultimaAppVersion: version,
    );

Map<String, dynamic> _jsonRelease({
  String estado = 'borrador',
  int cohort = 0,
}) =>
    {
      'id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
      'app': 'clientes',
      'version_name': '1.0.0',
      'version_code': 42,
      'package_name': 'com.ironbodygym.ironbody_clientes',
      'estado': estado,
      'cohort_percent': cohort,
      'size_bytes': 129863987,
      'notes': null,
      'created_at': '2026-11-30T20:50:52.765046+00:00',
      'activated_at': null,
      'paused_at': null,
      'revoked_at': null,
      'created_by': 'pipeline-r2-10',
      'activated_by': null,
    };

void main() {
  group('ReleaseActualizacion.fromJson', () {
    test('parsea la forma real de la 1.0 en borrador', () {
      final r = ReleaseActualizacion.fromJson(_jsonRelease());
      expect(r.id, '9ac4c84c-ed32-4835-ae4a-ae629db2cabc');
      expect(r.versionName, '1.0.0');
      expect(r.versionCode, 42);
      expect(r.estado, 'borrador');
      expect(r.esBorrador, isTrue);
      expect(r.cohortPercent, 0);
      expect(r.sizeBytes, 129863987);
      expect(r.notes, isNull);
      expect(r.createdAt, isNotNull);
      expect(r.activatedAt, isNull);
      expect(r.createdBy, 'pipeline-r2-10');
    });

    test('tolera campos ausentes y tipos raros sin lanzar', () {
      final r = ReleaseActualizacion.fromJson({
        'id': 'x',
        'version_code': '43',
        'cohort_percent': '25',
      });
      expect(r.versionCode, 43);
      expect(r.cohortPercent, 25);
      expect(r.estado, '');
      expect(r.sizeBytes, 0);
      expect(r.createdAt, isNull);
    });
  });

  group('respuestas de las RPC', () {
    test('errorDeRespuestaReleases distingue ok y código', () {
      expect(errorDeRespuestaReleases({'ok': true}), isNull);
      expect(
        errorDeRespuestaReleases({'ok': false, 'error': 'SOLO_DUENO'}),
        'SOLO_DUENO',
      );
      expect(errorDeRespuestaReleases({}), 'DESCONOCIDO');
    });

    test('releasesDeRespuesta lee la lista y se calla con error', () {
      final ok = releasesDeRespuesta({
        'ok': true,
        'releases': [_jsonRelease(), _jsonRelease(estado: 'activa')],
      });
      expect(ok, hasLength(2));
      expect(ok.last.esActiva, isTrue);
      expect(
        releasesDeRespuesta({'ok': false, 'error': 'SOLO_DUENO'}),
        isEmpty,
      );
      expect(releasesDeRespuesta({'ok': true}), isEmpty);
    });

    test('releaseDeRespuestaAccion y versionPausadaPrevia', () {
      final res = {
        'ok': true,
        'release': _jsonRelease(estado: 'activa', cohort: 25),
        'pausada_previa': {'id': 'otra', 'version_name': '0.12.0'},
      };
      final r = releaseDeRespuestaAccion(res);
      expect(r, isNotNull);
      expect(r!.cohortPercent, 25);
      expect(versionPausadaPrevia(res), '0.12.0');
      expect(versionPausadaPrevia({'ok': true, 'pausada_previa': null}),
          isNull);
      expect(releaseDeRespuestaAccion({'ok': true}), isNull);
    });
  });

  group('transiciones y rótulos', () {
    test('acciones por estado, gemelas del servidor', () {
      expect(accionesDeRelease('borrador'), [AccionRelease.activar]);
      expect(
        accionesDeRelease('activa'),
        [
          AccionRelease.activar,
          AccionRelease.pausar,
          AccionRelease.revocar,
        ],
      );
      expect(
        accionesDeRelease('pausada'),
        [AccionRelease.activar, AccionRelease.revocar],
      );
      expect(accionesDeRelease('revocada'), isEmpty);
      expect(accionesDeRelease('otra-cosa'), isEmpty);
    });

    test('rótulo de activar según el punto de partida', () {
      expect(rotuloActivarRelease('borrador'), 'Activar fase…');
      expect(rotuloActivarRelease('pausada'), 'Reanudar fase…');
      expect(rotuloActivarRelease('activa'), 'Subir fase…');
    });

    test('etiqueta de estado con la fase cuando aplica', () {
      ReleaseActualizacion r(String e, int c) =>
          ReleaseActualizacion.fromJson(_jsonRelease(estado: e, cohort: c));
      expect(etiquetaEstadoRelease(r('borrador', 0)), 'En borrador');
      expect(etiquetaEstadoRelease(r('activa', 25)), 'Activa · fase 25 %');
      expect(etiquetaEstadoRelease(r('pausada', 5)), 'Pausada · fase 5 %');
      expect(etiquetaEstadoRelease(r('revocada', 100)), 'Revocada');
    });
  });

  group('payloadAccionRelease (contrato C-17)', () {
    test('activar manda la cohorte; pausar/revocar no', () {
      expect(
        payloadAccionRelease(
            id: 'abc', accion: AccionRelease.activar, porcentaje: 25),
        {'p_id': 'abc', 'p_accion': 'activar', 'p_cohort_percent': 25},
      );
      expect(
        payloadAccionRelease(
            id: 'abc', accion: AccionRelease.pausar, porcentaje: 25),
        {'p_id': 'abc', 'p_accion': 'pausar', 'p_cohort_percent': null},
      );
      expect(
        payloadAccionRelease(id: 'abc', accion: AccionRelease.revocar),
        {'p_id': 'abc', 'p_accion': 'revocar', 'p_cohort_percent': null},
      );
    });
  });

  group('mensajeErrorRelease', () {
    test('traduce los códigos del servidor', () {
      expect(mensajeErrorRelease('SOLO_DUENO'), contains('dueño'));
      expect(mensajeErrorRelease('TRANSICION_INVALIDA'),
          contains('estado actual'));
      expect(mensajeErrorRelease('COHORTE_INVALIDA'), contains('0 a 100'));
      expect(mensajeErrorRelease('SERVIDOR_SIN_SOPORTE'),
          contains('aún no soporta'));
    });

    test('un código desconocido nunca se muestra crudo', () {
      final m = mensajeErrorRelease('XX_CODIGO_INTERNO_9');
      expect(m, isNot(contains('XX_CODIGO_INTERNO_9')));
      expect(m, contains('Inténtalo de nuevo'));
      expect(mensajeErrorRelease(null), m);
    });
  });

  group('estimacionFaseRelease', () {
    test('cuenta elegibles, ya en la nueva y sin registrar', () {
      final flota = [
        _cliente(1, '0.12.0'),
        _cliente(2, '0.12.0'),
        _cliente(3, '0.11.0'),
        _cliente(4, '0.10.0'),
        _cliente(5, '1.0.0'),
        _cliente(6, null),
      ];
      final release = ReleaseActualizacion.fromJson(_jsonRelease());
      final e25 = estimacionFaseRelease(
          flota: flota, release: release, porcentaje: 25);
      expect(e25.conVersion, 5);
      expect(e25.elegibles, 4);
      expect(e25.yaEnNueva, 1);
      expect(e25.sinRegistrar, 1);
      expect(e25.estimados, 1); // 4 × 25 %
      final e100 = estimacionFaseRelease(
          flota: flota, release: release, porcentaje: 100);
      expect(e100.estimados, 4);
      final e5 = estimacionFaseRelease(
          flota: flota, release: release, porcentaje: 5);
      expect(e5.estimados, 0); // 4 × 5 % = 0,2 → 0
    });
  });

  group('formatos', () {
    test('tamaño en MB con coma decimal', () {
      expect(formatoTamanoRelease(129863987), '123,8 MB');
      expect(formatoTamanoRelease(0), '—');
    });

    test('fecha corta', () {
      expect(formatoFechaRelease(DateTime(2026, 11, 30)), '30/11/2026');
      expect(formatoFechaRelease(null), '');
    });
  });
}
