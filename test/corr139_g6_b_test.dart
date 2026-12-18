/// corr139-g6 (segunda parte) — ítems 40 y 41 del consolidado
/// (panel del candado y servicio del candado).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/control_acceso.dart';
import 'package:ironbody_gym/ui/panel_candado.dart';

void main() {
  group('nº40 · candadoFilaVigente (G6-02)', () {
    final ahora = DateTime.utc(2026, 11, 24, 12, 0);

    test('fila sin caducidad: vigente', () {
      expect(candadoFilaVigente({'activo': 1}, ahora), isTrue);
      expect(
          candadoFilaVigente({'activo': 1, 'expira_ts': ''}, ahora),
          isTrue);
    });

    test('caducidad futura: vigente; pasada o exacta: NO cuenta',
        () {
      expect(
          candadoFilaVigente(
              {'expira_ts': '2026-11-24T13:00:00Z'}, ahora),
          isTrue);
      expect(
          candadoFilaVigente(
              {'expira_ts': '2026-11-24T11:00:00Z'}, ahora),
          isFalse,
          reason: 'el candado de 1 h vencido no se cuenta activo');
      expect(
          candadoFilaVigente(
              {'expira_ts': '2026-11-24T12:00:00Z'}, ahora),
          isFalse,
          reason: 'en el instante exacto de caducidad ya no '
              'bloquea (misma regla que evaluarBloqueoLocal)');
    });

    test('caducidad ilegible: cuenta vigente (no se esconde '
        'un candado por un dato sucio)', () {
      expect(
          candadoFilaVigente({'expira_ts': 'no-es-fecha'}, ahora),
          isTrue);
    });
  });

  group('nº41 · ancla esperada y reintento (G6-07)', () {
    test('contrato de fuente de acceso_bloqueo', () {
      final s = File('lib/acceso_bloqueo.dart').readAsStringSync();
      expect(s, contains('_anclaPersistida = _cargarAnclaPersistida();'),
          reason: 'iniciar() guarda el Future del ancla');
      expect(s, contains('await ancla;'),
          reason: '_evaluarUnaVez() espera el ancla antes de '
              'juzgar caducidades');
      expect(s, contains('_reintentosFallo < 2'),
          reason: 'reintento corto y acotado ante el fallo');
    });

    test('contrato de fuente del panel (nº40)', () {
      final s = File('lib/ui/panel_candado.dart').readAsStringSync();
      expect(s, contains('candadoFilaVigente(f, ahoraSrv)'));
      expect(s, contains('ahoraServidorEstimada()'));
    });
  });

  group('nº42 · la masiva dice la verdad del resultado', () {
    test('resumen con la cola vacía: cero de todo', () {
      final r = resumenResultadosMasivos(const []);
      expect(r.generados, 0);
      expect(r.omitidos, 0);
      expect(r.errores, 0);
      expect(textoResumenMasivo(const []), '0 PINs generados');
    });

    test('resumen mixto: generados, omitidos y errores', () {
      final r = resumenResultadosMasivos([
        {'ok': true, 'pin_temporal': '1234', 'cliente_id': 1},
        {'ok': false, 'omitido': true, 'cliente_id': 2},
        {'ok': false, 'error': 'boom', 'cliente_id': 3},
      ]);
      expect(r.generados, 1);
      expect(r.omitidos, 1);
      expect(r.errores, 1);
      expect(textoResumenMasivo([
        {'ok': true, 'pin_temporal': '1234', 'cliente_id': 1},
        {'ok': false, 'omitido': true, 'cliente_id': 2},
        {'ok': false, 'error': 'boom', 'cliente_id': 3},
      ]), '1 PIN generado · 1 omitido · 1 con error');
    });

    test('contrato de fuente: sin resultados no hay diálogo '
        'de éxito', () {
      final s = File('lib/ui/control_acceso.dart').readAsStringSync();
      // INTEGRACIÓN 1.48 R2 (decisión documentada): es
      // CONTRATO, no código. La guarda existe y manda en
      // la base 25cc2c29 y en F2D por igual — sobre la
      // local `listaResultados` (de `resultados!`), con el
      // mismo mensaje «no se generó ningún PIN» y el mismo
      // retorno sin diálogo; el literal viejo
      // `if (resultados.isEmpty)` ya contaba 0 apariciones
      // en la BASE (pin roto preexistente, no una pérdida
      // de F2D-34: ADJ_F2_A4 manda el «Generando…» por
      // fila, la confirmación al descartar y la jerarquía
      // del PIN, no esta guarda de la 1.39). El pin se
      // actualiza al nombre real de la variable.
      expect(s, contains('if (listaResultados.isEmpty)'));
      expect(s, contains('no se generó ningún PIN'));
    });
  });

  group('nº43 · sin-acceso: guarda tras cada await y vacío '
      'honesto', () {
    test('contrato de fuente de _cargar', () {
      final s = File('lib/ui/control_acceso.dart').readAsStringSync();
      // Los campos solo se asignan tras la guarda posterior
      // a cada await (locales nuevosSinAcceso/nuevosCasaIds).
      // Triestado: el local nace del record de la lectura
      // (resSin.lista) y el de Casa del await guardado.
      expect(s, contains('final nuevosSinAcceso = resSin.lista;'));
      expect(s, contains('final nuevosCasaIds = await fCasa;'));
      expect(s, isNot(contains('_sinAcceso = ((res as List?) ?? [])')),
          reason: 'la asignación directa tras el await de la '
              'RPC (la fuga de la recarga vieja) ya no existe');
      expect(s, contains('Sin resultados con estos filtros.'));
    });
  });

  group('nº44 · menú con la verdad persistida y Procesando '
      'pegado a la RPC', () {
    test('contrato de fuente de acciones_acceso', () {
      final s = File('lib/ui/acciones_acceso.dart').readAsStringSync();
      // 1.52 (cura offline de acceso): el orden se invirtió
      // A PROPÓSITO — la foto persistida decide primero
      // (obtener() abre el menú sin red y las acciones se
      // encolan como ops); esPersistido acota la rama del
      // acceso que NO está en la foto. El contrato nuevo es
      // ese orden, no el de la guarda vieja.
      final iObtener = s.indexOf(
          'final a = AccesoAppCache.instance.obtener(clienteId);');
      expect(iObtener, greaterThan(0));
      expect(s.indexOf('mostrarMenuAccionesAcceso', iObtener),
          greaterThan(iObtener),
          reason: 'la foto abre el menú de acciones');
      final iPersistido = s.indexOf(
          'else if (AccesoAppCache.instance.esPersistido)',
          iObtener);
      expect(iPersistido, greaterThan(iObtener),
          reason: 'esPersistido acota la rama sin foto');
      // El «Procesando…» ya no nace en la guarda compartida:
      // vive en _snackProcesando, llamado pegado a las RPC.
      final guarda = s.substring(
          s.indexOf('Future<void> _conGuardaAcceso'),
          s.indexOf('/// 1.39 (nº44): señal de procesamiento'));
      expect(guarda, isNot(contains("_snack(ctx, 'Procesando…');")));
      // A10-09·i: la señal vive UNA vez dentro del helper
      // único de ejecución, pegada a la operación, y las
      // acciones enrutan por ese helper.
      // 1.52 (cura offline): el helper ya no es _rpcAcceso
      // (RPC directa que moría sin red) sino _ejecutarAcceso
      // (encola la op y aplica el reflejo local); el contrato
      // — Procesando en el patrón único — es el mismo.
      final iHelper =
          s.indexOf('Future<ResultadoAccesoOffline> _ejecutarAcceso(');
      expect(iHelper, greaterThan(0));
      expect(
          s.substring(iHelper, iHelper + 900),
          contains('_snackProcesando(ctx);'));
      expect('await _ejecutarAcceso('.allMatches(s).length,
          greaterThanOrEqualTo(4),
          reason: 'las 4 acciones dicen Procesando tras '
              'confirmar, pegado a su operación vía '
              '_ejecutarAcceso');
    });
  });
}
