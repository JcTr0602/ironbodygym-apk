// VER-5 + VER-6 (Gestión): el veredicto suave local, los
// textos sin lenguaje de bloqueo (decisión de Jc: el
// mecanismo SOLO notifica), las funciones puras de la
// flota y la audiencia por versión de los anuncios.

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/version_aviso.dart';
import 'package:ironbody_gym/versiones_flota.dart';

AccesoCliente _cliente(int id, String nombre, String? version) =>
    AccesoCliente(
      clienteId: id,
      nombre: nombre,
      telefono: '5800000$id',
      activo: true,
      intentosFallidos: 0,
      bloqueadoHasta: null,
      estaBloqueado: false,
      ultimoAccesoEn: DateTime(2026, 11, 20, 10, 30),
      createdAt: null,
      ultimaAppVersion: version,
    );

void main() {
  group('compararVersionesEstricto', () {
    test('tabla de verdad básica', () {
      expect(compararVersionesEstricto('1.0', '0.12.0'), 1);
      expect(compararVersionesEstricto('0.12.0', '1.0'), -1);
      expect(compararVersionesEstricto('0.12', '0.12.0'), 0);
      expect(compararVersionesEstricto('1.39.0+101', '1.39.0'), 0);
      expect(compararVersionesEstricto('1.40', '1.39.9'), 1);
    });
    test('lo ilegible no se juzga', () {
      expect(compararVersionesEstricto('beta', '1.0'), isNull);
      expect(compararVersionesEstricto('1.0', ''), isNull);
      expect(compararVersionesEstricto('1.x', '1.0'), isNull);
      expect(esVersionJuzgable('0.12.0'), isTrue);
      expect(esVersionJuzgable('0.8-banco'), isFalse);
      expect(esVersionJuzgable(null), isFalse);
      expect(esVersionJuzgable(''), isFalse);
    });
  });

  group('veredictoVersionGestion', () {
    final hoy = DateTime(2026, 11, 26, 12);
    final ahora = DateTime.utc(2026, 11, 26, 17);

    VeredictoVersionGestion? v(
            String? instalada, Map<String, dynamic> ajustes) =>
        veredictoVersionGestion(
          instaladaCruda: instalada,
          ajustes: ajustes,
          hoyHabana: hoy,
          ahoraReal: ahora,
        );

    test('sin umbrales: mecanismo desarmado (null)', () {
      expect(v('1.39.0+101', const {}), isNull);
    });
    test('al día: ok', () {
      final r = v('1.40.0+102', {
        'gestion_version_ultima': '1.40.0',
        'gestion_version_minima': '1.39.0',
      });
      expect(r!.estado, 'ok');
      expect(r.requiereAviso, isFalse);
      expect(r.instalada, '1.40.0');
    });
    test('bajo la última: recomendada', () {
      final r = v('1.39.0', {
        'gestion_version_ultima': '1.40.0',
        'gestion_version_minima': '1.38.0',
      });
      expect(r!.estado, 'recomendada');
      expect(r.versionObjetivo, '1.40.0');
    });
    test('bajo la mínima con gracia por fecha: recomendada', () {
      final r = v('1.37.0', {
        'gestion_version_ultima': '1.40.0',
        'gestion_version_minima': '1.38.0',
        'gestion_version_minima_desde': '2027-01-01',
      });
      expect(r!.estado, 'recomendada');
    });
    test('bajo la mínima sin gracia: minima', () {
      final r = v('1.37.0', {
        'gestion_version_ultima': '1.40.0',
        'gestion_version_minima': '1.38.0',
        'gestion_version_minima_desde': '2026-01-01',
      });
      expect(r!.estado, 'minima');
      expect(r.esMinima, isTrue);
    });
    test('gracia por instante ISO a ambos lados', () {
      final futura = v('1.37.0', {
        'gestion_version_minima': '1.38.0',
        'gestion_version_minima_desde': '2999-01-01T00:00:00Z',
      });
      expect(futura!.estado, 'recomendada');
      final pasada = v('1.37.0', {
        'gestion_version_minima': '1.38.0',
        'gestion_version_minima_desde': '2020-01-01T00:00:00Z',
      });
      expect(pasada!.estado, 'minima');
    });
    test('instalada ilegible o ausente: sin veredicto', () {
      expect(v('beta', {'gestion_version_ultima': '1.40.0'}), isNull);
      expect(v(null, {'gestion_version_ultima': '1.40.0'}), isNull);
    });
    test('umbral ilegible se ignora, el otro manda', () {
      final r = v('1.39.0', {
        'gestion_version_ultima': 'uno.0',
        'gestion_version_minima': '1.38.0',
      });
      expect(r, isNotNull);
      expect(r!.ultima, isNull);
      expect(r.estado, 'ok');
    });
    test('la nota viaja al veredicto', () {
      final r = v('1.39.0', {
        'gestion_version_ultima': '1.40.0',
        'gestion_version_nota': 'Trae el cable.',
      });
      expect(r!.nota, 'Trae el cable.');
      expect(cuerpoVentanaVersionGestion(r), contains('Trae el cable.'));
    });
  });

  group('textos: nunca lenguaje de bloqueo (decisión de Jc)', () {
    const minima = VeredictoVersionGestion(
      estado: 'minima',
      instalada: '1.37.0',
      ultima: '1.40.0',
      minima: '1.38.0',
    );
    test('el cuerpo de mínima no prohíbe ni pausa nada', () {
      final cuerpo = cuerpoVentanaVersionGestion(minima);
      expect(cuerpo.toLowerCase(), isNot(contains('no puedes')));
      expect(cuerpo.toLowerCase(), isNot(contains('pausa')));
      expect(cuerpo.toLowerCase(), isNot(contains('bloque')));
      expect(cuerpo, contains('puedes seguir trabajando'));
      expect(textoBandaVersionGestion(minima),
          contains('puedes seguir trabajando'));
    });
    test('el WhatsApp pide el ZIP al número del dueño', () {
      final uri = uriWhatsAppVersionGestion(minima);
      expect(uri.host, 'wa.me');
      expect(uri.path, '/5358191577');
      expect(textoWhatsAppVersionGestion(minima),
          contains('Tengo la versión 1.37.0'));
    });
  });

  group('flota (versiones_flota)', () {
    final flota = [
      _cliente(1, 'Ana', '0.12.0'),
      _cliente(2, 'Beto', '0.12.0'),
      _cliente(3, 'Cora', '0.11.0'),
      _cliente(4, 'Dario', null),
      _cliente(5, 'Elena', '0.8-banco'),
      _cliente(6, 'Fidel', '1.0+7'),
    ];

    test('conteos por versión y sin registrar', () {
      final conteos = conteoPorVersion(flota);
      expect(conteos.length, 3);
      expect(conteos.first.version, '0.12.0');
      expect(conteos.first.clientes, 2);
      expect(sinVersionRegistrada(flota), 2); // null + ilegible
      expect(versionFlotaDe(flota[5]), '1.0'); // sin +build
    });
    test('filtro por texto y por versión', () {
      expect(filtrarFlota(flota, texto: 'ana').length, 1);
      expect(filtrarFlota(flota, version: '0.12.0').length, 2);
      expect(filtrarFlota(flota, version: '').length, 2);
      expect(filtrarFlota(flota).length, 6);
      expect(
          filtrarFlota(flota, texto: '58000003').single.nombre, 'Cora');
    });
    test('afectados por una mínima nueva', () {
      final af = afectadosPorMinima(flota, '0.12.0');
      expect(af.map((a) => a.clienteId), [3]);
      expect(afectadosPorMinima(flota, '1.0').length, 3);
      expect(afectadosPorMinima(flota, 'beta'), isEmpty);
    });
  });

  group('anuncios: audiencia por versión', () {
    Map<String, dynamic> fila({
      String modo = 'todas',
      Object? version,
    }) =>
        {
          'ok': true,
          'anuncios': [
            {
              'id': 7,
              'titulo': 'Aviso',
              'cuerpo_md': 'Cuerpo',
              'audiencia': 'clientes',
              'cliente_ids': <int>[],
              'descartable': true,
              'desde': null,
              'hasta': null,
              'activo': true,
              'creado_en': '2026-11-26T00:00:00Z',
              'actualizado_en': '2026-11-26T00:00:00Z',
              'audiencia_version_modo': modo,
              'audiencia_version': version,
            },
          ],
        };

    test('parseo: las claves nuevas llegan al modelo', () {
      final a = parseAnunciosAdmin(fila(modo: 'menor', version: '1.0')).single;
      expect(a.audienciaVersionModo, 'menor');
      expect(a.audienciaVersion, '1.0');
      expect(a.audienciaTexto,
          'Solo clientes · versiones anteriores a 1.0');
    });
    test('parseo: sin claves (servidor viejo) = sin filtro', () {
      final j = fila();
      (j['anuncios'] as List).first.remove('audiencia_version_modo');
      (j['anuncios'] as List).first.remove('audiencia_version');
      final a = parseAnunciosAdmin(j).single;
      expect(a.audienciaVersionModo, 'todas');
      expect(a.audienciaVersion, isNull);
      expect(a.audienciaTexto, 'Solo clientes');
    });
    test('reflejaGuardado juzga también el filtro', () {
      final filaOk = parseAnunciosAdmin(
              fila(modo: 'exacta', version: '0.12.0'))
          .single;
      DatosAnuncio datos(String modo, String? version) => DatosAnuncio(
            id: 7,
            titulo: 'Aviso',
            cuerpoMd: 'Cuerpo',
            audiencia: 'clientes',
            clienteIds: const [],
            descartable: true,
            desdeHabana: null,
            hastaHabana: null,
            activo: true,
            audienciaVersionModo: modo,
            audienciaVersion: version,
          );
      expect(
          anuncioReflejaGuardado(
              actual: filaOk,
              enviado: datos('exacta', '0.12.0'),
              desdeIsoEnviado: null,
              hastaIsoEnviado: null),
          isTrue);
      expect(
          anuncioReflejaGuardado(
              actual: filaOk,
              enviado: datos('menor', '0.12.0'),
              desdeIsoEnviado: null,
              hastaIsoEnviado: null),
          isFalse);
      expect(
          anuncioReflejaGuardado(
              actual: filaOk,
              enviado: datos('exacta', '0.11.0'),
              desdeIsoEnviado: null,
              hastaIsoEnviado: null),
          isFalse);
    });
    test('los códigos nuevos se traducen, nunca crudos', () {
      expect(mensajeErrorAnuncio('MODO_VERSION_INVALIDO'),
          contains('modo de audiencia por versión'));
      expect(mensajeErrorAnuncio('VERSION_INVALIDA'),
          contains('versión de la audiencia'));
    });
  });
}
