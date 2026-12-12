/// Gestión 1.50 · Oleada 1 A1 — guardas defensivas de sync.
///
/// Piezas (defectos verificados contra el código vivo por dos
/// modelos + adjudicación; Saco 1):
/// - A1-17·a: pull() re-chequea la sesión tras el cierre forzado
///   (la vía hermana pullLigeroAvisos ya lo hacía): si la purga/
///   signOut del cierre dejó la sesión muerta, la bajada NO corre
///   con el token de un entrenador expulsado.
/// - A1-18·a: _leerMapaTablasSeq relanza SessionExpired en vez de
///   tragarlo como «sin mapa» (la confirmación no puede salir
///   pullVerificado=true saltándose la compuerta).
/// - A1-19·c: _subirFotoSimple clasifica el 403 como permanente
///   (como la vía TUS) y espera un backoff breve entre intentos.
/// - A1-14·a: el finally de _conLock protege liberarSyncLock para
///   que los efectos posteriores (push pendiente / aviso de
///   éxito) corran siempre.
/// - A1-15·a: el tick del latido de _conLock envuelve su cuerpo en
///   try/catch con AppLog (nada de excepciones de zona periódica).
/// - A1-20·a: run() protege sus _persistirErrorCorrida como pull()
///   ya protege la suya: una persistencia que lanza dentro del
///   catch no puede escapar sin SyncResultado.
/// - A1-13·a: push() captura _sinSesionEnCorrida DENTRO del lock
///   al construir el resultado, con el mismo patrón que pull()
///   (sinSesionPull), no después de los conteos fuera del lock.
///
/// Cobertura: contrato de fuente sobre lib/sync.dart. Estas
/// piezas viven dentro del motor monolítico con candado, sesión
/// y red reales: montar el motor entero para cada guarda es
/// desproporcionado (precedente: corr_sync1_b04). Los contratos
/// fijan el sitio exacto, el orden y la forma de cada guarda.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final sync = File('lib/sync.dart').readAsStringSync();

  /// Cuerpo aproximado de un método: desde su firma hasta
  /// [largo] caracteres después.
  String cuerpo(String firma, int largo) {
    final i = sync.indexOf(firma);
    expect(i, isNonNegative, reason: 'no se encontró: $firma');
    return sync.substring(i, i + largo);
  }

  group('A1-17·a · pull() re-chequea sesión tras cierre forzado', () {
    test('la guarda loggedIn va tras _verificarCierreForzado y '
        'antes de construir el corte / bajar', () {
      final c = cuerpo('Future<SyncResultado> pull(', 2600);
      final iCierre = c.indexOf('await _verificarCierreForzado();');
      final iGuarda = c.indexOf('if (!AuthService().loggedIn) return;');
      final iCorte = c.indexOf('final cortePull = corte ??');
      expect(iCierre, isNonNegative);
      expect(iGuarda, greaterThan(iCierre),
          reason: 'la guarda debe ir DESPUÉS del cierre forzado');
      expect(iGuarda, lessThan(iCorte),
          reason: 'la guarda debe ir ANTES de bajar nada');
    });

    test('la vía hermana conserva su guarda (semántica espejo)',
        () {
      final c = cuerpo('Future<bool> pullLigeroAvisos()', 4200);
      final iCierre = c.indexOf('await _verificarCierreForzado();');
      final iGuarda = c.indexOf('if (!AuthService().loggedIn) return;');
      expect(iCierre, isNonNegative);
      expect(iGuarda, greaterThan(iCierre));
    });
  });

  group('A1-18·a · _leerMapaTablasSeq relanza SessionExpired', () {
    test('on SessionExpired con rethrow antes del catch genérico '
        'que devuelve null', () {
      final c = cuerpo('_leerMapaTablasSeq() async {', 1500);
      final iOn = c.indexOf('} on SessionExpired {');
      final iRethrow = c.indexOf('rethrow;', iOn);
      final iCatch = c.indexOf('} catch (_) {', iOn);
      expect(iOn, isNonNegative,
          reason: 'falta la cláusula on SessionExpired');
      expect(iRethrow, greaterThan(iOn));
      expect(iRethrow, lessThan(iCatch),
          reason: 'el rethrow debe estar en la cláusula '
              'SessionExpired, no en el catch genérico');
      // El catch genérico sigue devolviendo null («sin mapa»).
      expect(c.substring(iCatch, iCatch + 60), contains('return null'));
    });
  });

  group('A1-19·c · _subirFotoSimple: 403 permanente + backoff', () {
    test('el 403 devuelve false sin segundo intento (clasificación '
        'de la vía TUS)', () {
      final c = cuerpo('Future<bool> _subirFotoSimple(', 3600);
      expect(c, contains('if (r.statusCode == 403) return false;'));
      // La clasificación vive tras el log del rechazo y dentro
      // del intento (antes del on SessionExpired).
      final iLog = c.indexOf("'put_rechazado'");
      final i403 = c.indexOf('if (r.statusCode == 403) return false;');
      expect(i403, greaterThan(iLog));
    });

    test('hay un backoff con Future.delayed entre intentos', () {
      final c = cuerpo('Future<bool> _subirFotoSimple(', 4200);
      expect(c, contains('await Future.delayed('));
      expect(c, contains('if (intento < 1)'));
    });

    test('la vía TUS conserva su clasificación 403 permanente '
        '(la fuente de la que hereda la simple)', () {
      expect(sync, contains("throw _TusPermanente('403 Forbidden"));
    });
  });

  group('A1-14·a · _conLock: liberar el lock no puede tumbar los '
      'efectos posteriores', () {
    test('liberarSyncLock va en try/catch con AppLog y los dos '
        'efectos corren después', () {
      final c = cuerpo('Future<SyncMotivoNoCorrio?> _conLock(', 6500);
      final iTry = c.indexOf('try {\n        await _db.liberarSyncLock(owner);');
      final iLog = c.indexOf("'sync_liberar_lock_fallo'", iTry);
      final iPush = c.indexOf('_consumirPushPendienteTrasLock();', iTry);
      final iAviso = c.indexOf('_dispararAvisoExitoPendiente();', iTry);
      expect(iTry, isNonNegative,
          reason: 'liberarSyncLock debe ir protegido con try');
      expect(iLog, greaterThan(iTry),
          reason: 'el catch debe dejar AppLog');
      expect(iPush, greaterThan(iLog),
          reason: 'el re-disparo del push pendiente corre tras '
              'la liberación protegida');
      expect(iAviso, greaterThan(iPush),
          reason: 'el aviso de éxito pendiente corre al final');
    });
  });

  group('A1-15·a · el tick del latido de _conLock no lanza a la '
      'zona periódica', () {
    test('el cuerpo del Timer.periodic va en try/catch con AppLog '
        'y la renovación queda dentro', () {
      final c = cuerpo('Future<SyncMotivoNoCorrio?> _conLock(', 4200);
      final iTimer = c.indexOf('Timer.periodic(');
      final iTry = c.indexOf('try {', iTimer);
      final iRenovar = c.indexOf('renovarSyncLock(owner)', iTimer);
      final iCatch = c.indexOf('} catch (e) {', iRenovar);
      final iLog = c.indexOf("'sync_latido_fallo'", iCatch);
      expect(iTimer, isNonNegative);
      expect(iTry, greaterThan(iTimer));
      expect(iRenovar, greaterThan(iTry),
          reason: 'la renovación debe quedar DENTRO del try');
      expect(iCatch, greaterThan(iRenovar));
      expect(iLog, greaterThan(iCatch),
          reason: 'el catch del tick deja AppLog');
    });
  });

  group('A1-20·a · run() nunca escapa sin SyncResultado por una '
      'persistencia que lanza', () {
    test('existe el envoltorio Seguro con try/catch y AppLog', () {
      final c = cuerpo('Future<void> _persistirErrorCorridaSeguro({', 900);
      expect(c, contains('await _persistirErrorCorrida('));
      expect(c, contains('} catch (e) {'));
      expect(c, contains("'persistir_error_corrida_fallo'"));
    });

    test('TODAS las llamadas dentro de run() usan el envoltorio '
        'Seguro (ramas de veredicto + SessionExpired + catch '
        'genérico)', () {
      final iRun = sync.indexOf('Future<SyncResultado> run({');
      final iFin = sync.indexOf('_marcarRedescargaPorCorruptas', iRun);
      final run = sync.substring(iRun, iFin);
      final sinProteger =
          'await _persistirErrorCorrida('.allMatches(run).length;
      final protegidas =
          'await _persistirErrorCorridaSeguro('.allMatches(run).length;
      expect(sinProteger, 0,
          reason: 'queda una llamada sin proteger en run()');
      expect(protegidas, 11,
          reason: 'las 11 llamadas de run() deben ir por el '
              'envoltorio Seguro');
    });
  });

  group('A1-13·a · push() captura la marca de sesión DENTRO del '
      'lock', () {
    test('sinSesionPush se declara antes del _conLock, se captura '
        'dentro y el resultado la lee a ella', () {
      final iPush = sync.indexOf('Future<SyncResultado> push({');
      final iFin = sync.indexOf('Future<SyncResultado> pull(', iPush);
      final push = sync.substring(iPush, iFin);
      final iDecl = push.indexOf('var sinSesionPush = false;');
      final iLock = push.indexOf('await _conLock(');
      final iCaptura =
          push.indexOf('sinSesionPush = _sinSesionEnCorrida;');
      final iResultado = push.indexOf(
          'error: sinSesionPush ? mensajeSesionInvalida : null,');
      expect(iDecl, isNonNegative);
      expect(iDecl, lessThan(iLock),
          reason: 'la captura se declara FUERA (antes del lock)');
      expect(iCaptura, greaterThan(iLock),
          reason: 'la captura se asigna DENTRO del lock');
      expect(iCaptura, lessThan(iResultado));
      expect(iResultado, greaterThan(iLock));
      // El resultado ya NO lee la bandera viva fuera del lock.
      expect(
          push.contains(
              'error: _sinSesionEnCorrida ? mensajeSesionInvalida'),
          isFalse,
          reason: 'el resultado no debe leer _sinSesionEnCorrida '
              'tras los conteos fuera del lock');
    });

    test('pull() conserva su patrón sinSesionPull (el espejo)', () {
      final iPull = sync.indexOf('Future<SyncResultado> pull(');
      final iRes = sync.indexOf(
          'error: sinSesionPull ? mensajeSesionInvalida', iPull);
      expect(iRes, greaterThan(iPull),
          reason: 'el resultado de pull() lee su captura interna');
      final c = sync.substring(iPull, iRes);
      expect(c, contains('var sinSesionPull = false;'));
      expect(c, contains('sinSesionPull = true;'));
    });
  });
}
