// JORNADA 1.37 · BLOQUE C — S-18 y S-19.
//
// S-18: dosis desde el pomo — la venta desde el pomo de
// Gabriel descuenta SU pomo, suma comisión de 50 y el
// entrenador NO ve el saldo de su pomo en la pantalla; el
// agua suelta permite «A nombre de» otro entrenador y la
// dosis NO (solo titular del pomo o Yo).
// S-19: búsqueda real desde la LUPA — «jose» encuentra a
// «José» (sin tildes, 137-24) y un tramo intermedio del
// teléfono también; cobrar desde el resultado: resultado
// (1) → Cobrar de la ficha (2) → Continuar (3) deja el
// cobro en su preview de confirmación. Sub-caso: los
// recientes de la lupa se filtran para el no-dueño (el
// protegido no se pinta; el reciente no se borra).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';
import 'package:ironbody_gym/ui/servicios.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;
const _tidDuany = 969869611;
const _tidDueno = 735772141;

// ── S-18: siembra (pauta de jornada1_servicios) ──

Future<void> _sembrarBase(WidgetTester tester) async {
  await tester.runAsync(() async {
    final db = await LocalDb.instance.db;
    final ahora = ahoraHabana();
    for (final tid in [_tidGabriel, _tidDueno]) {
      await db.insert('turnos', {
        'turno_id': 'turno-j137c-$tid',
        'fecha_turno': hoyHabanaIso(),
        'turno': ahora.hour >= 12 ? 'tarde' : 'mañana',
        'hora_apertura': isoHabana(ahora),
        'hora_cierre': null,
        'telegram_id': tid,
        'estado': 'abierto_local',
        'cubre_a': null,
      });
    }
    await LocalDb.instance.upsertMirror('suplementos', 5, {
      'id': 5,
      'nombre': 'Pre-entreno Jornada',
      'precio': 2500,
      'stock': 4,
    }, 1);
    await LocalDb.instance.upsertMirror('servicio_pomos', 7, {
      'id': 7,
      'activo': 1,
      'titular_telegram_id': _tidGabriel,
      'es_principal': 0,
      'dosis_asignadas': 10,
      'dosis_repartidas': 0,
      'suplemento_id': 5,
    }, 1);
    await LocalDb.instance.upsertMirror('servicio_pomos', 8, {
      'id': 8,
      'activo': 1,
      'titular_telegram_id': _tidDueno,
      'es_principal': 1,
      'dosis_asignadas': 20,
      'dosis_repartidas': 0,
      'suplemento_id': 5,
    }, 1);
    await LocalDb.instance.upsertMirror('servicio_agua_movimientos', 1, {
      'id': 1,
      'tipo': 'entrada',
      'cantidad': 10,
      'costo_unitario': 100,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 20, {
      'id': 20,
      'nombre': 'Cliente Normal',
      'estado': 'activo',
      'cuenta_casa': 0,
    }, 1);
    await LocalDb.instance.setAjustes({'servicio_precio_agua': 300});
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {'telegram_id': _tidGabriel, 'nombre': 'Gabriel'},
          {'telegram_id': _tidDuany, 'nombre': 'Duany'},
          {'telegram_id': _tidDueno, 'nombre': 'Jc'},
        ]));
  });
}

Widget _hostServicios() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ServiciosScreen())),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _abrirServicios(
    WidgetTester tester, ContadorToques toques) async {
  await tester.pumpWidget(_hostServicios());
  await toques.tap(tester, find.text('abrir'));
  await jornadaDrenar(tester, vueltas: 6);
}

Future<void> _salirServicios(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ServiciosScreen))).pop();
  await jornadaDrenar(tester, vueltas: 4);
  await jornadaCerrarCascara(tester);
}

Future<void> _tapVisible(
    WidgetTester tester, ContadorToques toques, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await toques.tap(tester, finder);
}

// ── S-19: siembra ──

Future<void> _sembrarBusqueda() async {
  final hasta = isoHabana(ahoraHabana().add(const Duration(days: 30)))
      .substring(0, 10);
  await LocalDb.instance.upsertMirror('clientes', 30, {
    'id': 30,
    'nombre': 'José Pérez',
    'estado': 'activo',
    'pagado_hasta': hasta,
    'telefono': '58112233',
    'sexo': 'M',
  }, 1);
  await LocalDb.instance.upsertMirror('clientes', 31, {
    'id': 31,
    'nombre': 'Protegido Lupa',
    'estado': 'activo',
    'pagado_hasta': hasta,
    'telefono': '58113344',
    'protegido': 1,
  }, 1);
  await LocalDb.instance.upsertMirror('clientes', 32, {
    'id': 32,
    'nombre': 'Normal Lupa',
    'estado': 'activo',
    'pagado_hasta': hasta,
    'telefono': '58115566',
  }, 1);
}


/// F3B-09: despide la hoja de cierre de la venta (espejo
/// del helper de jornada1_servicios_test): el primer
/// toque es el del guión (contado) y se repite SIN contar
/// hasta que la ruta modal sale bajo el reloj falso.
Future<void> _despedirHojaCierre(
    WidgetTester tester, ContadorToques toques) async {
  await jornadaEsperar(tester, find.text('Listo'));
  await jornadaDrenar(tester, vueltas: 6);
  await toques.tap(tester, find.text('Listo'));
  for (var i = 0;
      i < 3 && find.byType(BottomSheet).evaluate().isNotEmpty;
      i++) {
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    if (find.byType(BottomSheet).evaluate().isEmpty) break;
    await tester.tap(find.text('Listo'));
  }
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
  await jornadaDrenar(tester, vueltas: 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('Jornada 1.37 S-18 · dosis desde el pomo', () {
    testWidgets(
        'la dosis descuenta el pomo del titular y suma '
        'comisión 50; el entrenador NO ve su saldo',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await _sembrarBase(tester);
      jornadaViewport(tester);
      final toques = ContadorToques();

      await _abrirServicios(tester, toques);
      await jornadaEsperar(tester, find.text('Dosis'));
      expect(find.text('10 dosis'), findsNothing,
          reason: 'el saldo del pomo es invisible al '
              'entrenador en su propia pantalla');
      expect(find.textContaining('Agua común: 10 pomos'),
          findsOneWidget,
          reason: 'el agua común sí se ve: es stock común');

      await toques.tap(tester, find.text('Dosis'));
      // F3B-09 (CONTRATO MOVIDO): el formulario cierra con
      // «Revisar» y el «Cobrar» vive en la revisión-recibo.
      await jornadaEsperar(tester, find.text('Revisar'));
      expect(find.text('A nombre de:'), findsNothing,
          reason: 'la dosis del entrenador no ofrece '
              'atribuirla a otro');
      await toques.tap(
          tester, find.textContaining('Cliente: sin identificar'));
      await jornadaEsperar(
          tester, find.text('Buscar por nombre o carnet…'));
      await toques.tap(tester, find.text('Cliente Normal'));
      await jornadaDrenar(tester, vueltas: 4);
      await toques.tap(tester, find.text('Revisar'));
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(tester, find.text('Cobrar'));
      await jornadaDrenar(tester, vueltas: 6);
      await _despedirHojaCierre(tester, toques);

      final ops = await jornadaOpsTodas('venta_servicio');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['tipo'], 'dosis_sin_agua');
      expect(payload['pomo_id'], 7,
          reason: 'la venta sale del pomo de Gabriel');
      expect((payload['comision_unitaria'] as num).toInt(), 50,
          reason: 'la comisión por dosis es 50');
      expect(payload['cliente_id'], 20);
      final pomo = (await LocalDb.instance
              .allMirror('servicio_pomos'))
          .firstWhere((p) => p['id'] == 7);
      expect(
          saldoPomoDesde(
              pomo: pomo,
              ventasEspejo: const [],
              salidasEspejo: const [],
              opsPendientes: ops),
          9,
          reason: 'el pomo del titular descuenta la dosis: '
              '10 − 1 = 9');
      expect(toques.n, 7,
          reason: 'entrada 1 + Dosis 1 + elegir cliente 1 + '
              'cliente 1 + Revisar 1 + Cobrar 1 + Listo 1 '
              '= 7 (F3B-09)');
      await _salirServicios(tester);
    });

    testWidgets(
        'dueño: el agua suelta permite «A nombre de» otro; '
        'la dosis NO (solo titular o Yo)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _sembrarBase(tester);
      jornadaViewport(tester);
      final toques = ContadorToques();

      await _abrirServicios(tester, toques);
      await jornadaEsperar(tester, find.text('Agua'));
      expect(find.text('20 dosis'), findsOneWidget,
          reason: 'el dueño SÍ ve el saldo de su pomo '
              'principal (contraste con el entrenador)');

      // Contraste en DOSIS: el desplegable no ofrece a Duany.
      await toques.tap(tester, find.text('Dosis'));
      await jornadaEsperar(tester, find.text('Revisar'));
      expect(find.text('A nombre de:'), findsOneWidget);
      await _tapVisible(
          tester,
          toques,
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(SelectorIron<int?>)));
      await tester.pumpAndSettle();
      expect(find.text('Duany'), findsNothing,
          reason: 'en dosis no se puede elegir a otro '
              'entrenador (diseño de Jc 2026-10-29)');
      await toques.tap(tester, find.text('Yo (dueño)').last);
      await tester.pumpAndSettle();
      await _tapVisible(tester, toques, find.text('Cancelar'));
      await jornadaDrenar(tester, vueltas: 4);
      // F3B-09: mismo fenómeno de la ruta modal que en
      // jornada1 — repetir sin contar hasta que salga.
      for (var i = 0;
          i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty;
          i++) {
        await tester.tap(find.text('Cancelar'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
      }
      await jornadaDrenar(tester, vueltas: 4);

      // AGUA a nombre de Duany: sí se puede (mismo diálogo:
      // también pasa por Revisar → Cobrar).
      await toques.tap(tester, find.text('Agua'));
      await jornadaEsperar(tester, find.text('Revisar'));
      await _tapVisible(
          tester,
          toques,
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(SelectorIron<int?>)));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Duany'));
      await toques.tap(tester, find.text('Duany').last);
      await tester.pumpAndSettle();
      await toques.tap(tester, find.text('Revisar'));
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(tester, find.text('Cobrar'));
      await jornadaDrenar(tester, vueltas: 6);
      await _despedirHojaCierre(tester, toques);

      final ops = await jornadaOpsTodas('venta_servicio');
      expect(ops, hasLength(1));
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['tipo'], 'agua_suelta');
      expect(payload.containsKey('pomo_id'), isFalse,
          reason: 'el agua sale del stock común, sin pomo');
      expect(payload['vendedor_id'], _tidDuany,
          reason: 'la venta de agua queda a nombre de Duany');
      expect(toques.n, 11,
          reason: 'entrada 1 + contraste dosis (Dosis + '
              'desplegable + Yo + Cancelar = 4) + agua '
              '(Agua + desplegable + Duany + Revisar + Cobrar '
              '+ Listo = 6) = 11 (F3B-09)');
      await _salirServicios(tester);
    });
  });

  group('Jornada 1.37 S-19 · búsqueda desde la lupa', () {
    testWidgets(
        '«jose» encuentra a «José» y el tramo intermedio '
        'del teléfono también; cobrar desde el resultado '
        'en 3 toques hasta la confirmación', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await _sembrarBusqueda();
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const LupaUniversalScreen(),
      ));
      await tester.pumpAndSettle();
      await jornadaDrenar(tester, vueltas: 6);

      // Nombre sin tildes (137-24).
      await tester.enterText(find.byType(TextField).first, 'jose');
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('José Pérez'));

      // Tramo intermedio del teléfono (1122 está en medio
      // de 58112233: ni prefijo ni sufijo de 4).
      await tester.enterText(find.byType(TextField).first, '1122');
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('José Pérez'));

      // Cobro desde el resultado, contando desde la lupa:
      // resultado (1) → Cobrar de la ficha (2) → Continuar
      // (3): el cobro queda en su preview de confirmación.
      final toques = ContadorToques();
      await toques.tap(tester, find.text('José Pérez'));
      await jornadaDrenar(tester, vueltas: 6);
      await jornadaEsperar(tester, find.text('Cobrar'));
      await toques.tap(tester, find.text('Cobrar'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Continuar'));
      await toques.tap(tester, find.text('Continuar'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Revisar cobro'));
      expect(toques.n, 3,
          reason: 'resultado + Cobrar + Continuar = 3 '
              'toques desde la lupa hasta dejar el cobro '
              'listo en su confirmación');
      // La confirmación deliberada encola el pago.
      await toques.tap(tester, find.text('Confirmar cobro'));
      await tester.pumpAndSettle();
      await jornadaEsperar(tester, find.text('Entendido'));
      final ops = await jornadaOpsTodas('pago_mensual');
      expect(ops, hasLength(1));
      final p = jornadaPayloadDe(ops.single);
      expect(p['cliente_id'], 30);
      expect(p['metodo'], 'efectivo');
      expect((p['monto'] as num).toInt(), 2000);
      await toques.tap(tester, find.text('Entendido'));
      await tester.pumpAndSettle();
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'recientes de la lupa filtrados para no-dueño: el '
        'protegido no se pinta y su reciente no se borra',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await _sembrarBusqueda();
      // Recientes de «la sesión anterior» (la del dueño):
      // un protegido y un cliente normal.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          'lupa_recientes_v1', ['cliente:31', 'cliente:32']);
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const LupaUniversalScreen(),
      ));
      await tester.pumpAndSettle();
      await jornadaDrenar(tester, vueltas: 6);

      await jornadaEsperar(tester, find.text('Normal Lupa'));
      expect(find.text('Protegido Lupa'), findsNothing,
          reason: 'X3-03: el reciente del protegido no se '
              'ofrece al entrenador, igual que en los '
              'resultados de búsqueda');
      expect(prefs.getStringList('lupa_recientes_v1'),
          contains('cliente:31'),
          reason: 'el filtro es de pintura: el reciente '
              'del dueño sigue guardado para su sesión');
      await jornadaCerrarCascara(tester);
    });
  });
}
