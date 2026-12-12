/// 1.50 · Oleada 2C — piezas A3d de fotos_foreground.
/// A3d-08: el sello `bateria_exencion_pedida` solo se
/// escribe tras el éxito de pedir la exención.
/// A3d-09: la rama de debounce marca el reintento.
/// A3d-10: en pausa el reintento no se reprograma.
/// (Contratos de fuente + funciones puras: el archivo
/// habla con el canal de plataforma del FGS, que no se
/// ejercita en el arnés; es el patrón de delta_1242_test.)
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_foreground.dart';

String get _src =>
    File('lib/fotos_foreground.dart').readAsStringSync();

String _cuerpo(String src, String desde, String hasta) =>
    src.substring(src.indexOf(desde), src.indexOf(hasta));

void main() {
  test('A3d-08 · el sello va tras comprobar y tras pedir, '
      'nunca antes', () {
    final c = _cuerpo(_src, 'solicitarExencionBateria() async',
        '@pragma');
    final iSello =
        c.indexOf("setMeta('bateria_exencion_pedida', '1')");
    final iComprobar =
        c.indexOf('isIgnoringBatteryOptimizations');
    final iPedir = c.indexOf('requestIgnoreBatteryOptimization');
    expect(iComprobar, greaterThanOrEqualTo(0));
    expect(iPedir, greaterThan(iComprobar));
    expect(iSello, greaterThan(iComprobar),
        reason: 'el sello antes de comprobar es el defecto: '
            'un fallo dejaba la meta en «pedida»');
    // Ambos caminos de éxito sellan; el de error no llega
    // a ningún setMeta (están antes del return de éxito).
    expect(
        "setMeta('bateria_exencion_pedida', '1')"
            .allMatches(c)
            .length,
        2,
        reason: 'yaActiva y pedida sellan; error no');
    final iError = c.indexOf('ResultadoPedirExencion.error');
    expect(iSello, lessThan(iError));
  });

  test('A3d-09 · la rama de debounce (<400 ms) marca el '
      'reintento pendiente antes de retornar', () {
    final c = _cuerpo(_src, 'iniciarSubidaFotosForeground() async',
        'Future<bool> detenerSubidaFotosForeground');
    final iDebounce = c.indexOf('milliseconds: 400');
    expect(iDebounce, greaterThanOrEqualTo(0));
    final rama = c.substring(iDebounce, iDebounce + 700);
    expect(rama.contains('_reintentoArranquePendiente = true;'),
        isTrue,
        reason: 'sin la marca, el disparo en la ventana de '
            'debounce se pierde (F1E-19 incompleto)');
    // Las tres ramas que no arrancan marcan: concurrencia,
    // debounce y pausa.
    expect(
        '_reintentoArranquePendiente = true;'.allMatches(c).length,
        greaterThanOrEqualTo(3));
  });

  group('A3d-10 · reintentoArranqueDebeProgramarse', () {
    test('en pausa o inactiva NO se programa (fuera el sondeo '
        'de 450 ms)', () {
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: true, estado: AppLifecycleState.paused),
          isFalse);
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: true,
              estado: AppLifecycleState.inactive),
          isFalse);
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: true,
              estado: AppLifecycleState.detached),
          isFalse);
    });

    test('en resumed (o sin estado) SÍ, y sin pendiente nunca',
        () {
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: true,
              estado: AppLifecycleState.resumed),
          isTrue);
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: true, estado: null),
          isTrue);
      expect(
          reintentoArranqueDebeProgramarse(
              pendiente: false,
              estado: AppLifecycleState.resumed),
          isFalse);
    });

    test('contrato: el finally consulta la decisión pura', () {
      final c = _cuerpo(_src, 'iniciarSubidaFotosForeground() async',
          'Future<bool> detenerSubidaFotosForeground');
      expect(c.contains('reintentoArranqueDebeProgramarse('),
          isTrue);
    });
  });

  group('A3d-12 · la parada apaga el reintento y bloquea '
      'arranques', () {
    test('detener limpia el pendiente, cancela el Timer y '
        'marca la parada en curso', () {
      final c = _cuerpo(_src,
          'Future<bool> detenerSubidaFotosForeground() async',
          'enum EstadoExencionBateria');
      final iStop = c.indexOf('stopService()');
      expect(c.indexOf('_reintentoArranquePendiente = false;'),
          lessThan(iStop));
      expect(c.indexOf('_timerReintentoArranque?.cancel();'),
          lessThan(iStop));
      expect(c.indexOf('_deteniendoFgs = true;'), lessThan(iStop),
          reason: 'el bloqueo de arranques nace antes de parar');
    });

    test('el reintento programado es un Timer (no un '
        'Future.delayed inalcanzable)', () {
      final c = _cuerpo(_src, 'iniciarSubidaFotosForeground() async',
          'Future<bool> detenerSubidaFotosForeground');
      expect(c.contains('_timerReintentoArranque = Timer('),
          isTrue);
      expect(c.contains('Future<void>.delayed('), isFalse);
    });

    test('iniciar respeta la parada en curso y el '
        'mantenimiento activo', () {
      final c = _cuerpo(_src, 'iniciarSubidaFotosForeground() async',
          'Future<bool> detenerSubidaFotosForeground');
      expect(c.contains('if (_deteniendoFgs) return;'), isTrue);
      expect(c.contains('await _mantenimientoActivoSeguro()'),
          isTrue,
          reason: 'durante la importación el arranque no '
              'reabre la base (mantenimientoActivo)');
    });
  });

  group('A3d-16 · resultadoPeticionServicioOk', () {
    test('éxito vale; fallo reportado NO se da por bueno', () {
      expect(
          resultadoPeticionServicioOk(
              const ServiceRequestSuccess()),
          isTrue);
      expect(
          resultadoPeticionServicioOk(ServiceRequestFailure(
              error: Exception('fallo de plataforma'))),
          isFalse,
          reason: 'en 8.17.0 el fallo llega como resultado, '
              'no como excepción: ignorarlo es el defecto');
    });

    test('al parar, «no iniciado» vale solo con '
        'noIniciadoVale', () {
      final noIniciado = ServiceRequestFailure(
          error: ServiceNotStartedException());
      expect(
          resultadoPeticionServicioOk(noIniciado,
              noIniciadoVale: true),
          isTrue,
          reason: 'parar lo que no corre ya cumple el '
              'objetivo de la parada');
      expect(resultadoPeticionServicioOk(noIniciado), isFalse,
          reason: 'para arrancar/actualizar, no iniciado '
              'es un fallo como otro cualquiera');
      expect(
          resultadoPeticionServicioOk(
              ServiceRequestFailure(error: Exception('otro')),
              noIniciadoVale: true),
          isFalse);
    });

    test('contrato: ninguna llamada al servicio queda sin '
        'comprobar en el archivo', () {
      // Toda mención a start/stop/updateService va asignada
      // a una variable de resultado o es la del helper
      // _pararServicioFgs (que la asigna).
      for (final linea in _src.split('\n')) {
        final t = linea.trim();
        if (t.startsWith('await FlutterForegroundTask.startService') ||
            t.startsWith(
                'await FlutterForegroundTask.stopService();') ||
            t.startsWith(
                'await FlutterForegroundTask.updateService')) {
          fail('llamada sin comprobar: $t');
        }
      }
      expect(_src.contains('_pararServicioFgs()'), isTrue);
      final detener = _cuerpo(_src,
          'Future<bool> detenerSubidaFotosForeground() async',
          'enum EstadoExencionBateria');
      expect(
          detener
              .contains('return resultadoPeticionServicioOk(r,'),
          isTrue,
          reason: 'detener devuelve el resultado REAL de la '
              'parada: la importación se fía de él');
    });
  });
}
