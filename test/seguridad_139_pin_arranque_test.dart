/// 1.39 · Argón H-04 — el PIN manda en el arranque en frío.
///
/// El veredicto (adjudicado CONFIRMADO contra `79ab3f4`):
/// la secuencia de arranque corría permisos — cuya RPC
/// espera la red, con timeout de 12 s — y los cierres
/// automáticos — cuyo diálogo ya se espera — ANTES que
/// la revisión de bloqueo. Tres patas: (1) la principal
/// quedaba visible y usable durante la ventana; (2) el
/// diálogo «Cierre automático» se presentaba antes que
/// el PIN; (3) un `paused` en la ventana sellaba la
/// actividad con `_pinEnPantalla` aún en false, y la
/// reapertura entraba sin bloqueo.
///
/// Aquí se fija el comportamiento corregido sobre la
/// cáscara REAL (arnés de Jornada, la misma pauta de
/// jornada137_seguridad_test S-11):
/// - H04-1: el velo cubre desde el primer frame (sin
///   Dock) y la pantalla de PIN es lo primero que se
///   presenta; al desbloquear, el velo cae y el Dock
///   vuelve.
/// - H04-2: con un cierre automático pendiente, su
///   diálogo NO se adelanta al candado: aparece después
///   de desbloquear.
/// - H04-3: minimizar durante la ventana NO sella la
///   actividad y el bloqueo salta igual — el bypass
///   queda cerrado.
/// - La decisión pura `debeSellarActividad` con la
///   ventana del arranque pendiente.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/home.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

/// Crea el PIN EXACTAMENTE como Ajustes (la pauta de
/// jornada137_seguridad_test): hashPinNuevo +
/// setPinHash, y fija el bloqueo a 15 min.
Future<void> _crearPinComoAjustes(String pin) async {
  final perfil = PerfilService.instance;
  await perfil.setPinHash(await perfil.hashPinNuevo(pin));
  await perfil.setBloqueoMinutos(15);
}

/// PIN 1234 con la inactividad YA vencida (última
/// actividad hace 60 min, bloqueo a los 15): el
/// arranque en frío debe empezar por el candado.
Future<void> _sembrarPinVencido(WidgetTester tester) async {
  await tester.runAsync(() async {
    await _crearPinComoAjustes('1234');
    await PerfilService.instance.setUltimaActividad(DateTime.now()
        .subtract(const Duration(minutes: 60))
        .millisecondsSinceEpoch);
  });
}

/// Lo que el barrido de cierres automáticos necesita
/// para cerrar un turno DE VERDAD: la caché de horarios
/// del gym (el día de ayer abierto, cierre de la mañana
/// a las 12:00) y el turno de ayer del dueño aún abierto
/// en la BD local.
Future<void> _sembrarCierreAutomaticoPendiente(
    WidgetTester tester) async {
  await tester.runAsync(() async {
    final ayer = ahoraHabana().subtract(const Duration(days: 1));
    String dos(int n) => n.toString().padLeft(2, '0');
    final fechaAyer =
        '${ayer.year}-${dos(ayer.month)}-${dos(ayer.day)}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'cache_horarios_gym',
        jsonEncode([
          {
            'dia_semana': ayer.weekday,
            'abierto': true,
            'cierre_1': '12:00',
            'cierre_2': '21:00',
          }
        ]));
    final db = await LocalDb.instance.db;
    await db.insert('turnos', {
      'turno_id': 'test-h04-cierre-ayer',
      'fecha_turno': fechaAyer,
      'turno': 'manana',
      'hora_apertura': '${fechaAyer}T07:00:00.000',
      'hora_cierre': null,
      'telegram_id': 735772141,
      'estado': 'abierto_local',
      'tiene_incidencias': 0,
      'turno_id_reconciliado': 0,
    });
  });
}

/// Monta la cáscara SIN drenar de más: los tests de la
/// ventana necesitan mirar el primer frame y los
/// instantes previos a que la secuencia avance.
Future<void> _montarHome(WidgetTester tester) async {
  jornadaViewport(tester);
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const HomeScreen()));
}

/// Teclea el PIN 1234 en el teclado de la pantalla de
/// bloqueo (la pauta de S-11b: el dígito de la pantalla
/// de PIN es el último del árbol con ese texto).
Future<void> _teclearPin(WidgetTester tester) async {
  for (final d in ['1', '2', '3', '4']) {
    await tester.tap(find.text(d).last);
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('H-04 · debeSellarActividad con la ventana del '
      'arranque pendiente (decisión pura)', () {
    test('paused con el arranque pendiente NO sella', () {
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: false, arranquePendiente: true),
          isFalse,
          reason: 'sellar ahí renovaba la ventana antes '
              'de que el PIN existiera: el bypass de H-04');
    });

    test('paused sin nada pendiente sella, como siempre',
        () {
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: false),
          isTrue);
    });

    test('paused con el PIN en pantalla no sella (A4), '
        'con o sin ventana', () {
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: true, arranquePendiente: true),
          isFalse);
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: true),
          isFalse);
    });

    test('ningún otro estado sella, con o sin ventana',
        () {
      for (final e in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.detached,
      ]) {
        expect(
            debeSellarActividad(e,
                pinEnPantalla: false, arranquePendiente: true),
            isFalse);
        expect(
            debeSellarActividad(e, pinEnPantalla: false),
            isFalse);
      }
    });
  });

  testWidgets(
      'H04-1 · el velo cubre desde el primer frame y el '
      'PIN es lo primero que se presenta', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarPinVencido(tester);

    await _montarHome(tester);
    // Primer frame: la principal va velada y sin Dock —
    // nada visible ni usable antes del candado.
    expect(find.byKey(const ValueKey('velo-arranque')),
        findsOneWidget,
        reason: 'la principal nace cubierta: la ventana '
            'de H-04 no existe ni un frame');
    expect(find.byKey(const ValueKey('marco-pilares')),
        findsNothing,
        reason: 'sin Dock bajo el velo');

    // El candado se presenta sin esperar a que permisos
    // vuelva de la red ni a los cierres: la revisión es
    // solo local.
    await jornadaEsperar(tester, find.byType(PinLockScreen));
    expect(find.byType(PinLockScreen), findsOneWidget);

    // PIN correcto: desbloquea, el velo cae y el Dock
    // vuelve — la principal queda como siempre.
    await _teclearPin(tester);
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.byType(PinLockScreen), findsNothing,
        reason: 'con el PIN correcto, la principal vuelve');
    expect(find.byKey(const ValueKey('velo-arranque')),
        findsNothing,
        reason: 'el velo se levanta tras la revisión');
    expect(find.byKey(const ValueKey('marco-pilares')),
        findsOneWidget);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'H04-2 · con cierre automático pendiente, el PIN '
      'va primero y el diálogo espera', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarPinVencido(tester);
    await _sembrarCierreAutomaticoPendiente(tester);

    await _montarHome(tester);
    await jornadaEsperar(tester, find.byType(PinLockScreen));
    expect(find.byType(PinLockScreen), findsOneWidget);
    expect(find.text('Cierre automático'), findsNothing,
        reason: 'ningún diálogo de arranque se adelanta '
            'al candado');

    await _teclearPin(tester);
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.byType(PinLockScreen), findsNothing);
    // Desbloqueado: ahora sí corre la serie y el aviso
    // del cierre automático se presenta.
    await jornadaEsperar(tester, find.text('Cierre automático'));
    expect(find.text('Cierre automático'), findsOneWidget,
        reason: 'el diálogo no se perdió: esperó su sitio '
            'detrás del PIN');
    await tester.tap(find.text('Todo en orden'));
    await jornadaDrenar(tester, vueltas: 4);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'H04-3 · minimizar durante la ventana no sella la '
      'actividad y al volver el bloqueo salta igual',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _sembrarPinVencido(tester);
    final selloViejo = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(selloViejo, isNotNull);

    await _montarHome(tester);
    // LA VENTANA: la app se minimiza antes de que la
    // revisión presente el PIN (en el orden viejo,
    // permisos seguiría esperando la red aquí). La
    // bajada va por su camino legal de estados (el de
    // S-11b: inactive → hidden → paused).
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    final selloTrasPausa = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(selloTrasPausa, selloViejo,
        reason: 'un paused en la ventana del arranque NO '
            'renueva la actividad: la sesión sigue vencida '
            'y el bypass de H-04 no existe');

    // LA VUELTA. (En el arnés, con el ciclo de vida en
    // paused la asincronía de plataforma no avanza y la
    // revisión queda congelada a mitad — en el teléfono
    // las lecturas locales terminan en segundo plano y
    // la pantalla ya está puesta al volver; en ambos
    // mundos es la vuelta la que deja el candado a la
    // vista, y eso es lo que se fija aquí.) La subida
    // también va por su camino legal (hidden → inactive
    // → resumed): el salto directo paused → resumed lo
    // rechaza el propio framework.
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await jornadaEsperar(tester, find.byType(PinLockScreen));
    expect(find.byType(PinLockScreen), findsOneWidget,
        reason: 'el bloqueo no se eludió minimizando: '
            'la inactividad sigue vencida (60 min > 15)');
    // Ni siquiera con el PIN ya en pantalla se selló
    // por detrás: la revisión del arranque, al ver el
    // bloqueo puesto por la revisión de la vuelta, no
    // renueva la ventana bajo un PIN sin resolver.
    final selloConPin = await tester.runAsync(
        () => PerfilService.instance.getUltimaActividad());
    expect(selloConPin, selloViejo,
        reason: 'con el PIN en pantalla no hay actividad '
            'que sellar, venga la revisión de donde venga');

    await _teclearPin(tester);
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.byType(PinLockScreen), findsNothing);
    expect(find.byKey(const ValueKey('velo-arranque')),
        findsNothing,
        reason: 'la secuencia del arranque completó: el '
            'velo cayó');
    // Cierre del guion: la app vuelve a segundo plano
    // por su camino legal. No es decorado: el observador
    // de ciclo de vida de supabase_flutter arranca al
    // `resumed` un temporizador periódico de refresco de
    // sesión (10 s, GoTrue) que solo se detiene al pasar
    // a segundo plano; un test que termina en primer
    // plano lo deja pendiente y la invariante del
    // framework («A Timer is still pending») caza el
    // CIERRE, no la conducta. Diagnosticado con zona
    // espía de temporizadores en este carril; S-11b no
    // lo veía porque sus guiones terminan minimizados.
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await jornadaCerrarCascara(tester);
  });
}
