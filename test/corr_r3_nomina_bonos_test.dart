/// Corrección ronda 3 (Neon · gestion-tipo-sis) — Nómina:
/// el resumen del plegable de Bonos contaba TAMBIÉN los
/// bonos rechazados («1 bono · +0 CUP» con un único bono
/// rechazado), contra su propio comentario y contra
/// NominaCalc, que nunca los suma. El dinero no se movía;
/// el CONTEO mentía.
///
/// Este test fija las dos cosas:
/// 1. El subtítulo cuenta solo los bonos que cuentan.
/// 2. REGRESIÓN DE DINERO: con un bono válido de 500
///    («ambos») y uno rechazado de 300, el neto total del
///    mes es exactamente base (1 cliente pagado × 150) +
///    500 por entrenador = 1.300 CUP entre los dos. Ni un
///    CUP más por el rechazado, ni uno menos por el válido.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/nomina.dart';

import 'jornada_ayudas.dart';

const _tidDueno = 735772141;
const _tidGabriel = 1403501391;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-N1 · el resumen de Bonos no cuenta el rechazado '
      'y el neto no se mueve', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final mes = hoyHabanaIso().substring(0, 7);
    await tester.runAsync(() async {
      // 1.41 (G41): el resumen de bonos vive en el acordeón
      // de cada entrenador, y la tarjeta con su acordeón
      // exige la persona: se siembra usuarios_apk como en
      // el test hermano de adelantos.
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'id': 'duany',
              'username': 'duany',
              'nombre': 'Duany',
              'telegram_id': 969869611,
            },
            {
              'id': 'gabriel',
              'username': 'gabriel',
              'nombre': 'Gabriel',
              'telegram_id': _tidGabriel,
            },
          ]));
      // Un cliente que pagó el mes (base 150 por entrenador).
      await LocalDb.instance.upsertMirror('pagos', 401, {
        'id': 401,
        'cliente_id': 20,
        'fecha': hoyHabanaIso(),
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
      await LocalDb.instance.upsertMirror('clientes', 20, {
        'id': 20,
        'nombre': 'Cliente De Prueba',
        'estado': 'activo',
        'cuenta_casa': 0,
      }, 1);
      final d = await LocalDb.instance.db;
      // Bono VÁLIDO de 500 para ambos (op pendiente de este
      // teléfono: la fusión lo muestra al instante).
      await d.insert('ops_queue', {
        'op_uuid': 'op-bono-valido-r3',
        'tipo': 'registrar_bono_nomina',
        'payload': jsonEncode({
          'bono_uuid': 'bono-valido-r3',
          'mes': mes,
          'entrenador': 'ambos',
          'monto': 500,
          'nota': 'Bono válido',
          'creado_en': hoyHabanaIso(),
        }),
        'estado': 'pendiente',
        'creada_ts': '${hoyHabanaIso()}T08:00:00.000-05:00',
        'telegram_id': _tidDueno,
      });
      // Bono RECHAZADO por el servidor (300, para Gabriel):
      // se muestra con su aviso, pero no cuenta ni suma.
      await d.insert('ops_queue', {
        'op_uuid': 'op-bono-rechazado-r3',
        'tipo': 'registrar_bono_nomina',
        'payload': jsonEncode({
          'bono_uuid': 'bono-rechazado-r3',
          'mes': mes,
          'entrenador': 'gabriel',
          'monto': 300,
          'nota': 'Bono rechazado',
          'creado_en': hoyHabanaIso(),
        }),
        'estado': 'rechazada',
        'creada_ts': '${hoyHabanaIso()}T08:05:00.000-05:00',
        'telegram_id': _tidDueno,
      });
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: NominaScreen(),
    ));
    await jornadaEsperar(tester, find.text('NETO TOTAL DEL MES'));

    // 2 · El dinero, fijado: (150 base + 500 bono) × 2
    // entrenadores = 1.300 CUP de neto total. El rechazado
    // (300) no suma ni un CUP.
    expect(find.text('${fmtMonto(1300)} CUP'), findsOneWidget,
        reason: 'neto total = 2 × (150 + 500); el bono '
            'rechazado no mueve el dinero');

    // 1.41 (G41): la tarjeta global «Bonos del mes»
    // desapareció — el resumen de bonos vive en el
    // subtítulo del acordeón «Movimientos y ajustes» de
    // CADA entrenador: se baja hasta el primer acordeón.
    await tester.scrollUntilVisible(
        find.text('Movimientos y ajustes').first, 200);
    await jornadaDrenar(tester);

    // 1 · El conteo del resumen: solo el bono que cuenta.
    // El bono válido es «ambos»: el resumen correcto sale
    // en los DOS acordeones (uno por entrenador), y en
    // ninguno entra el rechazado de Gabriel.
    expect(find.text('1 bono · +500 CUP'), findsNWidgets(2),
        reason: 'el resumen de cada entrenador cuenta SOLO '
            'el bono válido');
    expect(find.textContaining('2 bonos'), findsNothing,
        reason: 'el rechazado no entra en el conteo');
  });

  testWidgets(
      'R3-N1b · un mes con SOLO un bono rechazado reza '
      '«Sin movimientos este mes»', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final mes = hoyHabanaIso().substring(0, 7);
    await tester.runAsync(() async {
      // 1.41 (G41): personas sembradas (ver R3-N1 arriba).
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {
              'id': 'duany',
              'username': 'duany',
              'nombre': 'Duany',
              'telegram_id': 969869611,
            },
            {
              'id': 'gabriel',
              'username': 'gabriel',
              'nombre': 'Gabriel',
              'telegram_id': _tidGabriel,
            },
          ]));
      final d = await LocalDb.instance.db;
      await d.insert('ops_queue', {
        'op_uuid': 'op-bono-solo-rechazado-r3',
        'tipo': 'registrar_bono_nomina',
        'payload': jsonEncode({
          'bono_uuid': 'bono-solo-rechazado-r3',
          'mes': mes,
          'entrenador': 'gabriel',
          'monto': 300,
          'nota': 'Bono rechazado',
          'creado_en': hoyHabanaIso(),
        }),
        'estado': 'rechazada',
        'creada_ts': '${hoyHabanaIso()}T08:05:00.000-05:00',
        'telegram_id': _tidDueno,
      });
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: NominaScreen(),
    ));
    await jornadaEsperar(tester, find.text('NETO TOTAL DEL MES'));
    // 1.41 (G41): el resumen vive en el acordeón de cada
    // entrenador (ver R3-N1 arriba).
    await tester.scrollUntilVisible(
        find.text('Movimientos y ajustes').first, 200);
    await jornadaDrenar(tester);
    // La fórmula común del cero (antes: «1 bono · +0 CUP»):
    // sin bonos que cuenten, el subtítulo de cada acordeón
    // la usa (el único bono del mes es el rechazado).
    final subtituloBonos = find.descendant(
      of: find.ancestor(
          of: find.text('Movimientos y ajustes'),
          matching: find.byType(ExpansionTile)),
      matching: find.text('Sin movimientos este mes'),
    );
    expect(subtituloBonos, findsWidgets,
        reason: 'sin bonos que cuenten, el resumen usa la '
            'fórmula común del cero');
    expect(find.textContaining('1 bono ·'), findsNothing);
  });
}
