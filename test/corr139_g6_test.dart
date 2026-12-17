/// corr139-g6 — Correcciones adjudicadas de la oleada
/// Gestión 1.39, zona ACCESO/CANDADO (ítems 37–44 del
/// consolidado ADJUDICACION_OLEADA_GESTION.md; detalle en
/// g06_acceso_candado/ADJUDICACION_G6.md).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/auth.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(jornadaSetUpAll);

  testWidgets(
      'nº37 · doble toque en «Olvidé mi PIN»: un solo diálogo '
      'de confirmación', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final perfil = PerfilService.instance;
      await perfil.setPinHash(await perfil.hashPinNuevo('1234'));
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PinLockScreen()));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester, find.text('Olvidé mi PIN'));

    // Dos toques seguidos, sin drenar entre ellos: el segundo
    // cae dentro de la ventana del aviso previo a la purga.
    await tester.tap(find.text('Olvidé mi PIN'));
    await tester.tap(find.text('Olvidé mi PIN'),
        warnIfMissed: false);
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.text('Cerrar sesión'));
    expect(find.text('Cerrar sesión'), findsOneWidget,
        reason: 'la guarda anti-doble-toque impide apilar dos '
            'diálogos de confirmación');
    expect(find.textContaining('necesitarás tu contraseña'),
        findsOneWidget);
  });

  testWidgets(
      'nº38 · signOut sin servidor: termina acotado y la '
      'sesión local queda cerrada', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    expect(AuthService().session, isNotNull);
    final reloj = Stopwatch()..start();
    await tester.runAsync(() => AuthService().signOut());
    reloj.stop();
    expect(AuthService().session, isNull,
        reason: 'aunque el servidor no responda (127.0.0.1:9), '
            'el cierre local se completa por el respaldo');
    expect(reloj.elapsed, lessThan(const Duration(seconds: 30)),
        reason: 'reintento acotado con timeout: el cierre no '
            'queda esperando al servidor para siempre');
  });

  group('nº39 · caché de acceso: invalidar y generación', () {
    String src(String ruta) => File(ruta).readAsStringSync();

    test('las mutaciones invalidan antes de su RPC', () {
      final control = src('lib/ui/control_acceso.dart');
      for (final rpc in [
        'generar_acceso_cliente',
        'generacion_masiva_accesos',
      ]) {
        final iInv = control.indexOf('AccesoAppCache.instance.invalidar();',
            control.indexOf(rpc) - 1200);
        expect(iInv, greaterThan(0),
            reason: 'invalidar() presente junto a $rpc');
        expect(iInv, lessThan(control.indexOf(rpc)),
            reason: 'invalidar() va ANTES de la RPC $rpc');
      }
      final acciones = src('lib/ui/acciones_acceso.dart');
      // A10-09·i: el patrón se unificó — invalidar() vive
      // UNA vez, dentro del helper _rpcAcceso, ANTES de su
      // llamada Supabase, y las acciones de acceso enrutan
      // sus mutaciones por ese helper.
      // Cura offline de acceso (post-1.51): el mecanismo
      // CAMBIA por diseño — ya no hay RPC directa que
      // preceder: las ocho acciones se ENCOLAN vía
      // AccesoOfflineService y la invariante nº39 (la
      // generación del caché sube con la mutación, antes de
      // cualquier confirmación de red, para que una foto
      // vieja en vuelo no pise el estado nuevo) se cumple
      // DENTRO de ejecutar(): encola (queueOp) y refleja
      // (aplicarCambioLocal/invalidar, que suben la
      // generación) ANTES de empujar (_empujar). Se fija el
      // mecanismo vigente con el mismo nivel.
      final iHelper = acciones.indexOf(
          'Future<ResultadoAccesoOffline> _ejecutarAcceso(');
      expect(iHelper, greaterThan(0),
          reason: 'el helper de la cura existe');
      expect('_ejecutarAcceso('.allMatches(acciones).length,
          greaterThanOrEqualTo(5),
          reason: 'la definición + al menos 4 acciones de '
              'acciones_acceso enrutan por _ejecutarAcceso');
      final servicio = src('lib/acceso_offline.dart');
      final iEjecutar = servicio.indexOf(
          'Future<ResultadoAccesoOffline> ejecutar(');
      expect(iEjecutar, greaterThan(0));
      final cuerpoEjecutar =
          servicio.substring(iEjecutar, iEjecutar + 2600);
      final iQueue = cuerpoEjecutar.indexOf('queueOp(');
      final iReflejo =
          cuerpoEjecutar.indexOf('aplicarCambioLocal(');
      final iEmpujar = cuerpoEjecutar.indexOf('_empujar()');
      expect(iQueue, greaterThan(0));
      expect(iReflejo, greaterThan(iQueue),
          reason: 'tras encolar, el reflejo local sube la '
              'generación del caché');
      expect(iEmpujar, greaterThan(iReflejo),
          reason: 'el empuje de red va DESPUÉS de encolar y '
              'reflejar: la mutación nunca espera a la red');
    });

    test('la persistencia captura la generación', () {
      final cache = src('lib/acceso_app_cache.dart');
      expect(cache, contains('unawaited(_persistir(res, gen))'));
      expect(cache, contains('if (gen != _genDatos) return;'));
    });

    testWidgets(
        'tras limpiar(), la foto persistida no resucita al '
        'recargar', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await tester.runAsync(() async {
        await LocalDb.instance.setMeta(
          'acceso_app_cache_v1',
          jsonEncode({
            'verificado_en': '2026-11-23T10:00:00',
            'filas': [
              {
                'cliente_id': 97,
                'nombre': 'Cache G6',
                'telefono': '58112233',
                'activo': true,
                'tiene_sesion': false,
              },
            ],
          }),
        );
        await AccesoAppCache.instance.cargar();
      });
      expect(AccesoAppCache.instance.obtener(97), isNotNull);
      await tester.runAsync(() async {
        AccesoAppCache.instance.limpiar();
        // El borrado de la meta es asíncrono: se deja aterrizar.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await AccesoAppCache.instance.cargar();
      });
      expect(AccesoAppCache.instance.obtener(97), isNull,
          reason: 'la foto del usuario anterior no vuelve tras '
              'el borrado');
      expect(AccesoAppCache.instance.cargado, isFalse);
    });
  });
}
