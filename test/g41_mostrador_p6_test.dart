/// 1.41 · G41-MOSTRADOR pieza 6 (veredicto de campo
/// de Jc, 2026-11-30): el titular «N cosas te
/// esperan» era una suma falsa — en su captura, 72 =
/// 16 alertas de catálogo (stock o precio) + 56 de la
/// bandeja de avisos de WhatsApp que el sistema envía
/// solo cada mañana; ninguno necesitaba a Jc, y lo
/// que sí (1 vence hoy · 1 cumpleaños) ni entraba.
///
/// - La bandeja reporta por un canal nuevo
///   (alCambiarConteoAccion) su total SIN catálogo.
/// - El titular (conteoTitularEspera) suma solo lo
///   accionable: bandeja-acción + Buzón + vencen hoy
///   + cumpleaños. WhatsApp y catálogo quedan dentro
///   del panel, en su fila, sin inflar el número.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/home.dart' show gruposTitularTeEspera;
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  // 1.50 (B1a-04 · corrección declarada): la fórmula vieja
  // conteoTitularEspera (pieza 6) quedó sin llamadores al
  // pasar el titular a gruposTitularTeEspera (F3H-05) y se
  // retiró al unificar los contadores. Este grupo fija AHORA
  // la fórmula viva, con el mismo espíritu de la pieza 6:
  // catálogo y WhatsApp no suman; lo que exige la mano, sí.
  group('gruposTitularTeEspera (fórmula viva del titular)', () {
    test('el caso de la captura: catálogo y WhatsApp '
        'no le esperaban — el titular habría sido 0', () {
      final g = gruposTitularTeEspera(
          bandejaAccion: 0, buzon: 0, planes: 0, vencenHoy: 0, atrasados: 0);
      expect(g.porDecidir, 0);
      expect(g.vencenOAtrasados, 0);
    });

    test('lo que sí exige al dueño SÍ entra: vencen hoy '
        'y atrasados en su grupo', () {
      final g = gruposTitularTeEspera(
          bandejaAccion: 0, buzon: 0, planes: 0, vencenHoy: 1, atrasados: 2);
      expect(g.vencenOAtrasados, 3);
      expect(g.porDecidir, 0);
    });

    test('por decidir suma bandeja-acción, Buzón, planes '
        'y reportes Plus (B1a-04)', () {
      final g = gruposTitularTeEspera(
          bandejaAccion: 3,
          buzon: 2,
          planes: 1,
          vencenHoy: 0,
          atrasados: 0,
          reportesPlus: 4);
      expect(g.porDecidir, 10);
    });

    test('sin reportes Plus, por decidir no cambia', () {
      final g = gruposTitularTeEspera(
          bandejaAccion: 1, buzon: 0, planes: 0, vencenHoy: 5, atrasados: 0);
      expect(g.porDecidir, 1);
      expect(g.vencenOAtrasados, 5);
    });
  });

  testWidgets('bandeja directa: alCambiarConteoAccion '
      'reporta el total SIN las alertas de catálogo',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final conteos = <int>[];
    final acciones = <int>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: BandejaPorDecidir(
            incidencias: 2,
            onIr: (_) {},
            embebida: true,
            cargarRemotas: () async =>
                const ConteosRemotosPorDecidir(
                    vales: 0, plus: 0, comunidad: 0),
            cargarCongelaciones: () async =>
                (ok: true, pendientes: 0),
            cargarArqueos: () async => const [],
            cargarCatalogo: () async => 5,
            alCambiarConteo: conteos.add,
            alCambiarConteoAccion: acciones.add,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Total crudo = incidencias 2 + catálogo 5 = 7
    // (el titular propio de la bandeja no cambia).
    expect(conteos.last, 7,
        reason: 'el total crudo conserva el catálogo');
    // Total de acción = 7 − 5 = 2: solo las
    // incidencias por decidir.
    expect(acciones.last, 2,
        reason: 'el canal de acción descuenta las '
            'alertas de catálogo, que son informativas');
    expect(tester.takeException(), isNull);
  });

  test('contrato de fuente: Home consume el canal de '
      'acción y la fórmula pura', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home, contains('alCambiarConteoAccion'));
    // 1.50 (B1a-04): el titular consume la fórmula unificada.
    expect(home, contains('gruposTitularTeEspera('));
    expect(home, isNot(contains('int conteoTitularEspera')));
    expect(home, isNot(contains('_avisosPendientes : 0);')),
        reason: 'los avisos de WhatsApp ya no son un '
            'sumando del titular');
  });
}
