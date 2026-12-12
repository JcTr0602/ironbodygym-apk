/// 1.49.1 · LA CABECERA Y LA PALABRA DE SYNC (campo de
/// Jc, 2026-12-12) — la regresión y su contrato nuevo.
///
/// La regresión: con el aviso persistido («Falló la
/// sincronización»), la palabra de sync que P-GES-12
/// (1.48) pintaba DENTRO de la fila de la cabecera
/// costaba ~118 dp rígidos; la fila lo pagaba con su
/// único flexible — la zona de identidad (Expanded) —
/// y el avatar/menú colapsaba a ancho cero en el
/// teléfono del dueño (384 dp): la portada salía sin
/// logo ni menú, como en su captura. La misma clase de
/// pérdida que F2S-18 causó con el botón de actividad.
///
/// El contrato nuevo (adjudicación sobre las
/// propuestas de Ember E2/E3 del carril): la fila lleva
/// SOLO el icono de sync (con su insignia, su giro y su
/// frase completa en el tooltip) y la palabra completa
/// vive en la banda bajo la cabecera, únicamente en los
/// estados persistentes (bandaSyncVisible). La fila
/// tiene así coste fijo cerrado y la identidad conserva
/// su suelo de 48 dp en TODO estado y a 360/384 dp.
///
/// Sin pumpAndSettle a propósito: en «sincronizando» el
/// glifo gira en bucle (animación infinita) y el settle
/// no terminaría nunca; se bombea con duraciones.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/estado_sync.dart';
import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:ironbody_gym/ui/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _antes = DateTime(2026, 12, 12, 8, 0);

/// Al día: línea leída, sin novedades, cola vacía y una
/// sync buena registrada.
SyncStatus _alDia() => SyncStatus(
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
      ultimoSincronizado: _antes,
    );

/// El estado de la captura de Jc: el error de corrida
/// persistido («Falló la sincronización»).
SyncStatus _falloPersistido() => SyncStatus(
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
      ultimoSincronizado: _antes,
      avisoSyncCorto: 'Falló la sincronización',
      avisoSyncTs: _antes,
    );

SyncStatus _sincronizando() => SyncStatus(
      phase: SyncPhase.uploading,
      pending: 2,
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
    );

SyncStatus _sinConexion() => SyncStatus(
      enLinea: false,
      hayNovedades: false,
      lastOk: _antes,
    );

SyncStatus _sinVerificar() => const SyncStatus();

SyncStatus _porSubir() => SyncStatus(
      pending: 3,
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
      ultimoSincronizado: _antes,
    );

SyncStatus _porAtender() => SyncStatus(
      fueraCola: 2,
      fueraColaFallos: 2,
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
      ultimoSincronizado: _antes,
    );

SyncStatus _errorVivo() => SyncStatus(
      phase: SyncPhase.error,
      enLinea: true,
      hayNovedades: false,
      lastOk: _antes,
    );

SyncStatus _novedades() => SyncStatus(
      enLinea: true,
      hayNovedades: true,
      lastOk: _antes,
      ultimoSincronizado: _antes,
    );

Future<StreamController<SyncStatus>> _pintar(
  WidgetTester t, {
  required double ancho,
  required SyncStatus estado,
  double escalaTexto = 1.0,
}) async {
  t.view.physicalSize = Size(ancho, 800);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final ctl = StreamController<SyncStatus>.broadcast();
  addTearDown(ctl.close);
  await t.pumpWidget(MaterialApp(
    builder: (ctx, hijo) => MediaQuery(
      data: MediaQuery.of(ctx)
          .copyWith(textScaler: TextScaler.linear(escalaTexto)),
      child: hijo!,
    ),
    home: Scaffold(
      body: Column(
        children: [
          CabeceraMarco(
            rol: 'Dueño',
            nombre: 'Jctr0602',
            onSyncTap: () {},
            onLupa: () {},
            onActividad: () {},
            onAccionPerfil: (_) {},
            flujoSync: ctl.stream,
            estadoSyncInicial: estado,
          ),
        ],
      ),
    ),
  ));
  await t.pump();
  // Deja terminar la animación de la banda (240 ms).
  await t.pump(const Duration(milliseconds: 400));
  return ctl;
}

/// El contrato de la fila en un estado dado: identidad
/// con su suelo, acciones presentes y dentro del ancho,
/// y NINGÚN desborde tolerado (la palabra ya no vive en
/// la fila: no hay artefacto de fuente que disculpe).
void _filaIntacta(WidgetTester t, double ancho) {
  expect(t.takeException(), isNull,
      reason: 'la fila de la cabecera no debe desbordar '
          'en ningún estado (a ${ancho.toInt()} dp)');
  final perfil = find.byKey(const ValueKey('marco-perfil'));
  expect(perfil, findsOneWidget);
  final rectPerfil = t.getRect(perfil);
  expect(rectPerfil.width, greaterThanOrEqualTo(48),
      reason: 'la puerta del avatar/menú conserva su '
          'suelo táctil de 48 dp (fue lo que colapsó a '
          'cero en la captura de Jc)');
  final avatar = find.byType(CircleAvatar);
  expect(avatar, findsOneWidget);
  final rectAvatar = t.getRect(avatar);
  expect(rectAvatar.width, 34);
  expect(rectAvatar.left, greaterThanOrEqualTo(0));
  expect(rectAvatar.right, lessThanOrEqualTo(ancho));
  for (final k in const ['marco-actividad', 'marco-lupa', 'marco-sol']) {
    final f = find.byKey(ValueKey(k));
    expect(f, findsOneWidget, reason: '$k presente');
    expect(t.getRect(f).right, lessThanOrEqualTo(ancho),
        reason: '$k dentro del ancho');
  }
  expect(find.byKey(const ValueKey('marco-pildora')), findsOneWidget,
      reason: 'el icono de sync sigue en la fila');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'x');
    } catch (_) {}
  });

  group('bandaSyncVisible: la tabla de estados (PURO)', () {
    test('persistentes SÍ, transitorios y al día NO', () {
      expect(bandaSyncVisible(EstadoSyncCanonico.errorVivo), isTrue);
      expect(bandaSyncVisible(EstadoSyncCanonico.avisoPersistido), isTrue);
      expect(bandaSyncVisible(EstadoSyncCanonico.sinConexion), isTrue);
      expect(bandaSyncVisible(EstadoSyncCanonico.fueraColaFallos), isTrue);
      expect(bandaSyncVisible(EstadoSyncCanonico.sinVerificar), isTrue);
      expect(bandaSyncVisible(EstadoSyncCanonico.enCurso), isFalse);
      expect(bandaSyncVisible(EstadoSyncCanonico.porSubir), isFalse);
      expect(bandaSyncVisible(EstadoSyncCanonico.novedades), isFalse);
      expect(bandaSyncVisible(EstadoSyncCanonico.alDia), isFalse);
    });
  });

  for (final ancho in <double>[384, 360]) {
    testWidgets(
        'REGRESIÓN a ${ancho.toInt()} dp: con «Falló la '
        'sincronización» la identidad NO desaparece y la '
        'palabra completa vive en la banda', (t) async {
      await _pintar(t, ancho: ancho, estado: _falloPersistido());
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget,
          reason: 'el estado persistente enseña su banda');
      expect(find.text('Falló la sincronización'), findsOneWidget,
          reason: 'la palabra completa, sin elipsis, en la '
              'banda — no en la fila');
    });

    testWidgets(
        'a ${ancho.toInt()} dp: «Al día» no enseña banda '
        '(cero espacio muerto) y la fila queda intacta', (t) async {
      await _pintar(t, ancho: ancho, estado: _alDia());
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsNothing);
      expect(find.text('Al día'), findsNothing,
          reason: 'la palabra no se pinta en la fila');
    });

    testWidgets(
        'a ${ancho.toInt()} dp: sincronizando y por subir '
        'NO enseñan banda (transitorios: giro e insignia '
        'dicen el estado) y la fila queda intacta', (t) async {
      final ctl = await _pintar(t, ancho: ancho, estado: _sincronizando());
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsNothing);
      expect(find.text('Sincronizando'), findsNothing);
      ctl.add(_porSubir());
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsNothing);
      expect(find.text('3 por subir'), findsNothing,
          reason: '«por subir» se dice con la insignia del '
              'icono, no con texto en la fila ni en la banda');
    });

    testWidgets(
        'a ${ancho.toInt()} dp: sin conexión, sin '
        'verificar, error vivo y por atender enseñan su '
        'banda con la palabra exacta', (t) async {
      final ctl = await _pintar(t, ancho: ancho, estado: _sinConexion());
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
      expect(find.text('Sin conexión'), findsOneWidget);

      ctl.add(_sinVerificar());
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
      expect(find.text('Sin verificar'), findsOneWidget);

      ctl.add(_errorVivo());
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
      expect(find.text('Error'), findsOneWidget);

      ctl.add(_porAtender());
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
      expect(find.text('2 por atender'), findsOneWidget);

      ctl.add(_novedades());
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      _filaIntacta(t, ancho);
      expect(find.byKey(const ValueKey('banda-sync')), findsNothing,
          reason: '«hay novedades» es transitorio: sin banda');
    });
  }

  testWidgets(
      'ESTABILIDAD: las posiciones de la fila son LAS '
      'MISMAS en «Al día» y en «Falló la sincronización» '
      '(nada se mueve cuando cambia el estado)', (t) async {
    final ctl = await _pintar(t, ancho: 384, estado: _alDia());
    final antes = <String, Rect>{
      for (final k in const [
        'marco-perfil',
        'marco-actividad',
        'marco-lupa',
        'marco-pildora',
        'marco-sol',
      ])
        k: t.getRect(find.byKey(ValueKey(k))),
    };
    ctl.add(_falloPersistido());
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    for (final k in antes.keys) {
      expect(t.getRect(find.byKey(ValueKey(k))), antes[k],
          reason: '$k no cambia de sitio ni de tamaño al '
              'entrar el estado ancho');
    }
  });

  testWidgets(
      'ESCALA DE TEXTO 1.3 a 360 dp con el aviso '
      'persistido: ni desborde ni identidad perdida; la '
      'palabra se envuelve en la banda', (t) async {
    await _pintar(t, ancho: 360, estado: _falloPersistido(), escalaTexto: 1.3);
    _filaIntacta(t, 360);
    expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
    expect(find.text('Falló la sincronización'), findsOneWidget);
  });

  testWidgets(
      'El toque del icono de sync sigue vivo con el '
      'aviso persistido (el detalle se abre igual)', (t) async {
    var toques = 0;
    t.view.physicalSize = const Size(384, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final ctl = StreamController<SyncStatus>.broadcast();
    addTearDown(ctl.close);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            CabeceraMarco(
              rol: 'Dueño',
              nombre: 'Jctr0602',
              onSyncTap: () => toques++,
              onLupa: () {},
              onActividad: () {},
              onAccionPerfil: (_) {},
              flujoSync: ctl.stream,
              estadoSyncInicial: _falloPersistido(),
            ),
          ],
        ),
      ),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const ValueKey('marco-pildora')));
    await t.pump();
    expect(toques, 1);
  });
}
