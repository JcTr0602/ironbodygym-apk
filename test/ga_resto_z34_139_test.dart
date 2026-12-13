/// G-A resto Z3/Z4 (1.39) — G-A-29, 31, 32, 33, 34, 35.
///
/// - G-A-29: desmarcar todos los perfiles de la comparativa
///   NO resucita «los 3 con más»: tabla vacía con su texto.
/// - G-A-31: la tarjeta «por confirmar» de Mi Nómina lee la
///   foto con el lector único: importes como TEXTO pintan el
///   neto, no «el detalle aún no llega».
/// - G-A-32: prepararCierre con incompleto/noCalculados →
///   el diálogo y la tarjeta dicen «la cifra es parcial».
/// - G-A-33: si guardar las excepciones del calendario
///   falla, la excepción editada NO se pinta como guardada.
/// - G-A-34: con error de carga, el hub no pinta franjas
///   («Sin asignar») ni semana («0/2») como dato.
/// - G-A-35: el desglose por día de Mi Turno compone los
///   adelantos con el overlay espejo+cola del total.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/adelantos.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cierre_turno.dart';
import 'package:ironbody_gym/ui/comparativa_entrenadores.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/hub_turnos.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';
import 'package:ironbody_gym/ui/mi_turno.dart';
import 'package:ironbody_gym/ui/turnos_calendario.dart';
import 'package:uuid/uuid.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('G-A-32 · aviso de cifra parcial (puro)', () {
    test('incompleto con noCalculados compone la frase', () {
      expect(
          textoAvisoCierreParcial(
              {'incompleto': true, 'noCalculados': 2}),
          'Hay 2 cambios sin importe calculable: '
          'la cifra es parcial');
    });

    test('sin marca o sin conteo, no hay aviso', () {
      expect(
          textoAvisoCierreParcial(
              {'incompleto': false, 'noCalculados': 2}),
          isNull);
      expect(
          textoAvisoCierreParcial(
              {'incompleto': true, 'noCalculados': 0}),
          isNull);
      expect(textoAvisoCierreParcial(const {}), isNull);
    });
  });

  group('G-A-31 · lector único de la foto (puro)', () {
    test('importes como texto se leen, no salen null', () {
      final imp = AdelantosService.importesDeFotoLiquidacion({
        'base': '15600',
        'bonos': '500',
        'comisiones': '200',
        'adelantos': '7200',
        'deuda_entrante': '0',
        'neto': '9100',
      });
      expect(imp, isNotNull);
      expect(imp!.base, 15600);
      expect(imp.neto, 9100);
      expect(imp.adelantos, 7200);
    });
  });

  testWidgets('G-A-32 · la tarjeta de cierre dice que la '
      'cifra es parcial', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const TarjetaCierreTurnoScreen(prep: {
        'fechaTurno': '2026-11-16',
        'turno': 'Tarde',
        'horaApertura': '2026-11-16T13:00:00',
        'pagosCount': 3,
        'pendientesCount': 2,
        'pendientesCup': 4000,
        'pendientesUsd': 0,
        'revisionCount': 0,
        'incompleto': true,
        'noCalculados': 2,
      }),
    ));
    await tester.pump();
    expect(
        find.textContaining('sin importe calculable: '
            'la cifra es parcial'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-32 · sin marca de incompleto, la tarjeta '
      'no dice parcial', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const TarjetaCierreTurnoScreen(prep: {
        'fechaTurno': '2026-11-16',
        'turno': 'Tarde',
        'horaApertura': '2026-11-16T13:00:00',
        'pagosCount': 3,
        'pendientesCount': 2,
        'pendientesCup': 4000,
        'pendientesUsd': 0,
        'revisionCount': 0,
        'incompleto': false,
        'noCalculados': 0,
      }),
    ));
    await tester.pump();
    expect(find.textContaining('cifra es parcial'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-29 · desmarcar todos los perfiles no '
      'resucita el top 3', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final n = ahoraHabana();
    final pref = '${n.year.toString().padLeft(4, '0')}-'
        '${n.month.toString().padLeft(2, '0')}';
    final hoy = '$pref-15';
    await tester.runAsync(() async {
      var seq = 0;
      // 4 perfiles con actividad, totales descendentes.
      final datos = <(String, int)>[
        ('Ana', 4000),
        ('Beto', 3000),
        ('Carla', 2000),
        ('Dario', 1000),
      ];
      for (var i = 0; i < datos.length; i++) {
        await LocalDb.instance.upsertMirror('pagos', i + 1, {
          'id': i + 1,
          'fecha': hoy,
          'monto': datos[i].$2,
          'registrado_por_nombre': datos[i].$1,
        }, ++seq);
      }
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: ComparativaEntrenadoresScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(
        tester, find.widgetWithText(FilterChip, 'Dario'));
    // Sin tocar: mandan los 3 con más (Ana, Beto, Carla).
    expect(find.widgetWithText(FilterChip, 'Ana'), findsOneWidget);
    // Desmarcar uno a uno los 3 elegidos.
    for (final nombre in ['Ana', 'Beto', 'Carla']) {
      await tester.tap(find.widgetWithText(FilterChip, nombre));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await jornadaDrenar(tester, vueltas: 3);
    // La tabla queda VACÍA con su texto; no vuelve el top 3.
    expect(find.textContaining('Sin perfiles elegidos'),
        findsOneWidget);
    // Y se puede volver a elegir desde los chips.
    await tester.tap(find.widgetWithText(FilterChip, 'Dario'));
    await tester.pump(const Duration(milliseconds: 120));
    await jornadaDrenar(tester, vueltas: 3);
    expect(find.textContaining('Sin perfiles elegidos'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-31 · Mi Nómina pinta el neto de una foto '
      'con importes como texto', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirrorTexto(
          'nomina_liquidada', '2026-10|gabriel', {
        'id': '2026-10|gabriel',
        'mes': '2026-10',
        'entrenador': 'gabriel',
        'entrenador_telegram_id': 1403501391,
      }, 10);
      await LocalDb.instance.upsertMirrorTexto(
          'nomina_liquidada_snapshot', '2026-10|gabriel', {
        'id': '2026-10|gabriel',
        'mes': '2026-10',
        'entrenador': 'gabriel',
        'entrenador_telegram_id': 1403501391,
        // La foto que el cast duro no leía: TEXTO.
        'base': '15600',
        'bonos': '500',
        'comisiones': '200',
        'adelantos': '7200',
        'deuda_entrante': '0',
        'neto': '9100',
      }, 11);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    await jornadaEsperar(
        tester, find.textContaining('Nómina de octubre'));
    expect(find.textContaining('Neto recibido'), findsOneWidget);
    expect(find.textContaining('El detalle aún no llega'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-34 · hub con error de carga: ni franjas '
      'ni semana como dato', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE turnos_apertura');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: HubTurnosScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    await jornadaEsperar(tester,
        find.textContaining('No se pudo cargar la información'));
    // La tarjeta de error con reintento está…
    expect(find.widgetWithText(FilledButton, 'Reintentar'),
        findsOneWidget);
    // …y NO se pintan como dato ni las franjas ni la semana.
    expect(find.textContaining('Sin asignar'), findsNothing);
    expect(find.text('Semana'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-33 · si el guardado falla, la excepción '
      'no se pinta como guardada', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // Día futuro (no domingo) con excepción. Endurecido
    // contra el fin de mes (deuda de la suite de
    // entrega, 2026-11-30): la búsqueda ya no se ata al
    // mes en curso — el último día del mes no existe tal
    // día y el test caía por su propia preparación. Si
    // el mes en curso se agota, salta al siguiente; en
    // 27 días siempre hay un día futuro no-domingo.
    final hoy = ahoraHabana();
    DateTime? fecha;
    for (var i = 1; i <= 27; i++) {
      final d = DateTime(hoy.year, hoy.month, hoy.day + i);
      if (d.weekday != 7) {
        fecha = d;
        break;
      }
    }
    expect(fecha, isNotNull,
        reason: 'sin día futuro válido en los próximos '
            '27 días');
    final f = fecha!;
    final iso = '${f.year.toString().padLeft(4, '0')}-'
        '${f.month.toString().padLeft(2, '0')}-'
        '${f.day.toString().padLeft(2, '0')}';
    await tester.runAsync(() async {
      final aj = await LocalDb.instance.getAjustes();
      aj['horario_excepciones'] = {
        iso: {'manana': 'Gabriel'},
      };
      await LocalDb.instance.setAjustes(aj);
      // El guardado va a fallar: no hay tabla de ops.
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE ops_queue');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: CalendarioTurnosScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    // Si el día cayó en un mes posterior (fin de mes),
    // se avanza el calendario hasta su mes: la pantalla
    // abre en el mes en curso y su rejilla solo pinta
    // el mes mostrado.
    final mesesSaltar =
        (f.year - hoy.year) * 12 + (f.month - hoy.month);
    for (var m = 0; m < mesesSaltar; m++) {
      await tester
          .tap(find.byIcon(Icons.chevron_right_rounded));
      await jornadaDrenar(tester, vueltas: 4);
    }
    // Abrir el día con excepción.
    await jornadaEsperar(
        tester, find.widgetWithText(InkWell, '${f.day}'));
    await tester.tap(find.widgetWithText(InkWell, '${f.day}'));
    await jornadaDrenar(tester, vueltas: 4);
    await jornadaEsperar(tester,
        find.textContaining('Volver al patrón'));
    // Borrar la excepción y guardar (falla por la BD rota).
    await tester
        .tap(find.textContaining('Volver al patrón'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaEsperar(tester,
        find.textContaining('No se pudieron guardar'));
    // 1.50 (A9d-21): con el guardado fallido el diálogo
    // queda ABIERTO (lo editado se puede reintentar): se
    // cierra a mano antes de reabrir el día.
    expect(find.widgetWithText(FilledButton, 'Guardar'),
        findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await jornadaDrenar(tester, vueltas: 4);
    // Reabrir el día: la excepción SIGUE ahí (restaurada),
    // así que el botón de borrarla vuelve a ofrecerse.
    await tester.tap(find.widgetWithText(InkWell, '${f.day}'));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.textContaining('Volver al patrón'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('G-A-35 · el desglose por día descuenta los '
      'adelantos con el overlay del total', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    const tid = 1403501391;
    final hoy = hoyHabanaIso();
    await tester.runAsync(() async {
      var seq = 0;
      // Cobro en efectivo pendiente de hoy: +2000.
      await LocalDb.instance.upsertMirror('pagos', 1, {
        'id': 1,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'entregado': 0,
        'telegram_user_id': tid,
        'cliente_id': 10,
      }, ++seq);
      // Adelanto del espejo de 1000, ANULADO en cola: el
      // total ya no lo descuenta; el desglose tampoco.
      await LocalDb.instance.upsertMirror('adelantos', 1, {
        'id': 1,
        'fecha': hoy,
        'monto': 1000,
        'metodo': 'efectivo',
        'en_pendiente': 1,
        'descuenta_a': tid,
        'op_uuid': 'uuid-espejo-adelanto-1',
      }, ++seq);
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'anular_adelanto',
        payload: {'adelanto_id': 1},
      );
      // Adelanto recién registrado, aún sin espejo: el
      // total lo descuenta ya; el desglose también.
      await LocalDb.instance.queueOp(
        opUuid: const Uuid().v4(),
        tipo: 'registrar_adelanto',
        payload: {
          'origen': 'caja_turno',
          'metodo': 'efectivo',
          'descuenta_a': tid,
          'monto': 500,
          'fecha': hoy,
        },
      );
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: MiTurnoScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    await jornadaEsperar(tester,
        find.textContaining('Total a entregar'));
    // Total canónico: 2000 − 500 (solo el de la cola) = 1500.
    // E1-G3: las cifras se pintan con fmtMonto.
    expect(find.textContaining('Total a entregar a Jc: 1.500'),
        findsWidgets);
    // El desglose por día cuadra con el total: 1500, no 1000
    // (lo que daría el espejo crudo: 2000 − 1000).
    for (var i = 0; i < 8; i++) {
      if (find.text('1.500 CUP').evaluate().isNotEmpty) break;
      await tester.drag(
          find.byType(ListView).first, const Offset(0, -500));
      await jornadaDrenar(tester, vueltas: 2);
    }
    expect(find.text('1.500 CUP'), findsOneWidget);
    expect(find.text('1.000 CUP'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
