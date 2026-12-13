/// Gestión 1.50 · Oleada 6B — huecos A4A del actualizador.
///
/// Contratos de fuente sobre lib/actualizador_*.dart, con el
/// criterio de la línea: el actualizador se ejerce en el
/// banco real al cierre de la versión; aquí se fija el
/// sitio, el orden y la forma de cada corrección.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizador_estado.dart';

void main() {
  final controlador =
      File('lib/actualizador_controlador.dart').readAsStringSync();

  group('A4A-36 · la foto de apertura nace limpia por pasada y '
      'el flujoVacio la lleva entera', () {
    final transporte =
        File('lib/actualizador_transporte.dart').readAsStringSync();
    final descarga =
        File('lib/actualizador_descarga.dart').readAsStringSync();
    test('crearParaUrl limpia la foto; registrarErrorApertura '
        'acepta y fija el host; los dos sitios lo pasan', () {
      final i = transporte.indexOf('Future<http.Client> crearParaUrl(');
      expect(transporte.substring(i, i + 500),
          contains('ultimaConexion.limpiar();'));
      expect(transporte, contains('{String? host})'));
      expect(
          'registrarErrorApertura(etapa, error, host: uri.host)'
              .allMatches(transporte)
              .length,
          1);
      expect(
          transporte,
          contains("registrarErrorApertura('tls_error', e,\n"
              '              host: uri.host);'));
    });
    test('el detalle flujoVacio suma lk/fm/ea/ho de la foto', () {
      expect(descarga, contains("'lk=\${ultimaConexion?.direccionesLookup"));
      expect(descarga, contains("'fm=\${ultimaConexion?.familiasLookup"));
      expect(descarga, contains("'ea=\${ultimaConexion?.errorApertura"));
      expect(descarga, contains("'ho=\${ultimaConexion?.host"));
    });
  });

  group('A4A-35 · EstadoDescarga.fromJson valida los rangos de '
      'bytes', () {
    Map<String, dynamic> jsonBase() => {
          'release_id': 'r35',
          'version_code': 200,
          'size_bytes': 1000,
          'downloaded_bytes': 400,
          'sha256': 'b' * 64,
          'estado': 'descargando',
        };
    test('un JSON sano parsea; size 0, downloaded negativo o '
        'mayor que size devuelven null', () {
      expect(EstadoDescarga.fromJson(jsonBase()), isNotNull);
      expect(
          EstadoDescarga.fromJson(jsonBase()..['size_bytes'] = 0),
          isNull);
      expect(
          EstadoDescarga.fromJson(jsonBase()..['size_bytes'] = -5),
          isNull);
      expect(
          EstadoDescarga.fromJson(
              jsonBase()..['downloaded_bytes'] = -1),
          isNull);
      expect(
          EstadoDescarga.fromJson(
              jsonBase()..['downloaded_bytes'] = 1001),
          isNull);
      expect(
          EstadoDescarga.fromJson(jsonBase()
            ..['parche_size_bytes'] = 100
            ..['parche_downloaded_bytes'] = 101),
          isNull);
      // downloaded == size es válido (recién completada).
      expect(
          EstadoDescarga.fromJson(
              jsonBase()..['downloaded_bytes'] = 1000),
          isNotNull);
    });
  });

  group('A4A-32 · la híbrida mide sus cotas con Stopwatch', () {
    final hibrida =
        File('lib/actualizador_descarga_hibrida.dart').readAsStringSync();
    test('esperarParadaNativa y el corte sin progreso ya no usan '
        'DateTime.now()', () {
      expect(hibrida, contains('final reloj = Stopwatch()..start();'));
      expect(hibrida, contains('final relojAvance = Stopwatch()..start();'));
      expect(hibrida, contains('relojAvance.reset();'));
      expect(hibrida, contains('if (relojAvance.elapsed > corteSinProgreso) {'));
      expect(hibrida.contains('ultimoAvance'), isFalse);
      expect(hibrida.contains('DateTime.now().add(cota)'), isFalse);
    });
  });

  group('A4A-31 · la escritura se clasifica escritura y fallar() '
      'no explota si persistir falla', () {
    final descarga =
        File('lib/actualizador_descarga.dart').readAsStringSync();
    test('el bucle del cuerpo tiene on FileSystemException → '
        'ClaseErrorDescarga.escritura', () {
      expect(descarga, contains('} on FileSystemException catch (e) {'));
      expect(descarga,
          contains('errorFlujo = ClaseErrorDescarga.escritura;'));
    });
    test('fallar protege su persistir con try/catch y devuelve el '
        'resultado con la clase', () {
      final i = descarga.indexOf('Future<ResultadoDescarga> fallar(');
      final tramo = descarga.substring(i, i + 1300);
      expect(tramo, contains('final estadoFallido = est.copyWith('));
      expect(tramo, contains('est = estadoFallido;'));
      expect(tramo, contains('error: clase,'));
    });
  });

  group('A4A-28 · una fase terminal sin su archivo degrada a '
      'ofrecida', () {
    EstadoDescarga base(FaseDescarga fase) => EstadoDescarga(
          releaseId: 'r28',
          versionCode: 200,
          sizeBytes: 1000,
          downloadedBytes: 1000,
          sha256: 'a' * 64,
          fase: fase,
        );
    test('reconciliar: lista sin definitivo → ofrecida sin '
        'bytes; verificando con parcial NO se degrada', () async {
      final dir = await Directory.systemTemp.createTemp('a4a28_');
      addTearDown(() => dir.delete(recursive: true));
      final almacen = AlmacenActualizacion(dir);
      final degradado = await almacen.reconciliar(base(FaseDescarga.lista));
      expect(degradado.fase, FaseDescarga.ofrecida);
      expect(degradado.downloadedBytes, 0);
      // verificando con parcial presente: sigue su curso.
      await almacen.parcial.writeAsBytes(List.filled(400, 1));
      final enCurso = await almacen.reconciliar(
          base(FaseDescarga.verificando)
              .copyWith(downloadedBytes: 400));
      expect(enCurso.fase, FaseDescarga.verificando);
    });
    test('reconciliarParche: parcheListo sin archivos → '
        'ofrecida', () async {
      final dir = await Directory.systemTemp.createTemp('a4a28p_');
      addTearDown(() => dir.delete(recursive: true));
      final almacen = AlmacenActualizacion(dir);
      final degradado = await almacen.reconciliarParche(
          base(FaseDescarga.parcheListo)
              .copyWith(parcheDownloadedBytes: 300));
      expect(degradado.fase, FaseDescarga.ofrecida);
      expect(degradado.parcheDownloadedBytes, 0);
    });
  });

  group('A4A-27 · la reanudación en «verificando» rescata el '
      'definitivo promovido', () {
    test('_descargarCompleta consulta _rescatarDefinitivoPromovido '
        'con fase verificando antes de descargar', () {
      expect(controlador,
          contains('Future<EstadoDescarga?> '
              '_rescatarDefinitivoPromovido('));
      final i = controlador.indexOf(
          'Future<EstadoDescarga?> _descargarCompleta(');
      final tramo = controlador.substring(i, i + 1100);
      expect(
          tramo,
          contains('if (estado.fase == FaseDescarga.verificando) {'));
      expect(tramo,
          contains('await _rescatarDefinitivoPromovido('));
    });
  });

  group('A4A-25 · el despertador de cabeceras se arma al nacer '
      'la pasada', () {
    final descarga =
        File('lib/actualizador_descarga.dart').readAsStringSync();
    test('_pasada arma _despertarCabeceras antes de la '
        'renovación y la carrera de cabeceras reusa ese '
        'completer', () {
      final i = descarga.indexOf('Future<ResultadoDescarga> _pasada({');
      final tramo = descarga.substring(i, i + 5200);
      final iArma = tramo.indexOf('_despertarCabeceras = Completer<void>();');
      final iRenueva = tramo.indexOf('renovarUrl(of)');
      expect(iArma, isNonNegative);
      expect(iRenueva, greaterThan(iArma),
          reason: 'el arma va ANTES de la renovación');
      expect(descarga,
          contains('final despertar = _despertarCabeceras ?? '
              'Completer<void>();'));
    });
  });

  group('A4A-21 · descartar espera también al run Dart en curso',
      () {
    test('tras esperarParadaNativa, descartar espera _runActivo '
        'con cota y sale sin borrar si no paró', () {
      final i = controlador.indexOf('Future<void> descartar() async {');
      final tramo = controlador.substring(i, i + 1900);
      final iNat = tramo.indexOf('esperarParadaNativa()');
      final iRun = tramo.indexOf('if (_runActivo != null) {');
      expect(iRun, greaterThan(iNat));
      expect(tramo, contains('if (_runActivo != null) return;'));
      expect(tramo.indexOf('almacen.descartar();'),
          greaterThan(iRun));
    });
  });

  group('A4A-20 · pausar/cancelar detienen la escalera de '
      'auto-reintento y su espera es monótona', () {
    test('pausar y cancelarDescarga ponen _detenerEscalera y la '
        'escalera la honra con Stopwatch', () {
      expect(controlador, contains('bool _detenerEscalera = false;'));
      expect(
          'if (_runActivo != run || _detenerEscalera) {'
              .allMatches(controlador)
              .length,
          1);
      final iPausar = controlador.indexOf('void pausar() {');
      expect(controlador.substring(iPausar, iPausar + 300),
          contains('_detenerEscalera = true;'));
      final iCanc = controlador.indexOf('void cancelarDescarga() {');
      expect(controlador.substring(iCanc, iCanc + 300),
          contains('_detenerEscalera = true;'));
      final iEsc = controlador.indexOf('const escalera = [');
      final tramo = controlador.substring(iEsc, iEsc + 2400);
      expect(tramo, contains('Stopwatch()..start()'));
      expect(tramo.contains('DateTime.now().add(espera)'), isFalse,
          reason: 'la espera ya no usa reloj de pared');
    });
  });

  group('A4A-16 · descartar no cancela la vía nativa dos veces',
      () {
    test('en descartar() la cancelación nativa llega solo vía '
        'cancelarDescarga()', () {
      final i = controlador.indexOf('Future<void> descartar() async {');
      expect(i, isNonNegative);
      final tramo = controlador.substring(i, i + 1100);
      expect(tramo, contains('cancelarDescarga();'));
      expect('descargaNativaCancelar()'.allMatches(tramo).length, 0,
          reason: 'la doble cancelación nativa literal debe '
              'desaparecer de descartar()');
    });
  });
}
