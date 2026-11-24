/// JORNADA 1.37 · Bloque B — S-12: aviso de congelación ANTES de
/// cobrar en los 4 caminos (E-01).
///
/// Guion (GUIONES.md S-12): un cliente con congelación VIGENTE
/// (al día, para que todos los caminos ofrezcan cobrarle) salta
/// el aviso «Cliente en congelación» ANTES del diálogo de pago
/// desde (a) la ficha, (b) Listas (botón de cobro rápido de la
/// fila, pestaña «Al día»), (c) el Directorio/Buscar (el mismo
/// botón compartido) y (d) el Dock «Cobrar» de la principal
/// (pantalla Cobrar → «Pagar»). Los 4 pasan por el embudo
/// `pagoDialogo`. Cancelar no deja NINGUNA op de pago en cola;
/// en la ficha, aceptar abre el diálogo de pago.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/ficha.dart';
import 'package:ironbody_gym/ui/listas.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

/// Cliente AL DÍA con congelación aprobada EN CURSO (la misma
/// siembra de jornada1_congelacion 137-26).
Future<void> _sembrarCongeladoAlDia() async {
  final hoy = ahoraHabana();
  await LocalDb.instance.upsertMirror('clientes', 20, {
    'id': 20,
    'nombre': 'Pausa Jornada',
    'estado': 'activo',
    'pagado_hasta': _iso(hoy.add(const Duration(days: 20))),
    'telefono': '58112233',
    'carnet': '900115',
    'sexo': 'M',
  }, 1);
  await LocalDb.instance.upsertMirror('cliente_congelaciones', 1, {
    'id': 'cg-jornada-b',
    'cliente_id': 20,
    'cliente_nombre': 'Pausa Jornada',
    'motivo_categoria': 'viaje',
    'motivo': 'Viaje de trabajo',
    'estado': 'aprobada',
    'desde': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta': _iso(hoy.add(const Duration(days: 8))),
    'inicio_efectivo': _iso(hoy.subtract(const Duration(days: 2))),
    'hasta_efectivo': _iso(hoy.add(const Duration(days: 8))),
    'dias_a_extender': 10,
  }, 1);
}

Future<void> _preparar(WidgetTester tester) async {
  await jornadaPreparar(tester);
  await jornadaSesionDueno(tester);
  await tester.runAsync(_sembrarCongeladoAlDia);
  jornadaViewport(tester);
}

/// El aviso está en pantalla, ANTES del diálogo de pago, y
/// cancelar no deja op alguna.
Future<void> _esperarAvisoYCancelar(
    WidgetTester tester, ContadorToques toques) async {
  await jornadaEsperar(tester, find.text('Cliente en congelación'));
  expect(find.text('Cliente en congelación'), findsOneWidget);
  expect(find.textContaining('ya no se le devolverán'), findsOneWidget);
  expect(find.text('Pago — Pausa Jornada'), findsNothing,
      reason: 'el aviso es PREVIO: el diálogo de pago aún no abrió');
  await toques.tap(tester, find.text('Cancelar'));
  await jornadaDrenar(tester, vueltas: 6);
  expect(find.text('Cliente en congelación'), findsNothing);
  final ops = await tester.runAsync(() => jornadaOpsTodas('pago_mensual'));
  expect(ops, isEmpty,
      reason: 'cancelar en el aviso no deja ninguna op de pago');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('S-12a · ficha: aviso previo; cancelar no cobra; '
      'aceptar abre el pago', (tester) async {
    final toques = ContadorToques();
    await _preparar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const FichaScreen(clienteId: 20),
    ));
    await jornadaEsperar(tester, find.text('Cobrar'));
    await toques.tap(tester, find.text('Cobrar'));
    await _esperarAvisoYCancelar(tester, toques);

    // Segunda vez: aceptar el aviso abre el diálogo de pago.
    await toques.tap(tester, find.text('Cobrar'));
    await jornadaEsperar(tester, find.text('Cliente en congelación'));
    await toques.tap(tester, find.text('Cobrar de todos modos'));
    await jornadaEsperar(tester, find.text('Pago — Pausa Jornada'));
    expect(find.text('Pago — Pausa Jornada'), findsOneWidget);
    // ignore: avoid_print
    print('S-12a toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });

  testWidgets('S-12b · Listas («Al día»): el pausado no '
      'lleva botón rápido (G1-09); sin acción fantasma',
      (tester) async {
    // Re-fijado (suite 1.39): el guion original suponía el
    // botón rápido en la fila del pausado y el aviso previo
    // al tocarlo. G1-09 (nº77 del consolidado, oleada)
    // retiró de «Al día» TODAS las acciones de vencimiento
    // de la Casa y del pausado (sinAccionesVencimiento:
    // cobrar a la Casa y avisar/cobrar a un congelado son
    // acciones imposibles) — la misma familia de guarda
    // D-4 que S-12c adjudicó para Buscar. El aviso previo
    // de congelación sigue vivo donde el cobro sí existe:
    // la ficha (S-12a) y el deslize del Directorio (S-12c).
    final toques = ContadorToques();
    await _preparar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const ListasScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    // La pestaña lleva su conteo («Al día (1)», texto exacto:
    // el «contiene» caza también el chip de la fila).
    await jornadaEsperar(tester, find.text('Al día (1)').first);
    // «Al día» es la ÚLTIMA pestaña: a 420 dp nace fuera de
    // pantalla y un tap a ciegas no la toca — se arrastra la
    // barra hasta traerla (1 toque de arrastre).
    toques.n++;
    await tester.drag(find.byType(TabBar), const Offset(-320, 0));
    await jornadaDrenar(tester, vueltas: 4);
    await toques.tap(tester, find.text('Al día (1)').first);
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.text('Pausa Jornada'));
    expect(find.byType(BotonCobroRapidoFila), findsNothing,
        reason: 'G1-09: en «Al día» el pausado no lleva '
            'cobro rápido ni campana — sin acción fantasma');
    // ignore: avoid_print
    print('S-12b toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });

  testWidgets('S-12c · Directorio (Buscar): sin botón rápido '
      'para el cliente en pausa (guarda D-4); el deslize '
      '«Cobrar mes» avisa antes y cancelar no cobra',
      (tester) async {
    // ADJUDICACIÓN contra el árbol: el guion suponía el botón
    // rápido del Directorio, pero Buscar lo SUPRIME para el
    // cliente en pausa (buscar.dart: accionCobro null si
    // _enPausaFila — regla D-4 «sin acción fantasma», la
    // misma guarda que el guion S-05 nombra: «no pausa»).
    // El camino de cobro que queda en el Directorio es el
    // deslize de la fila («Cobrar mes»), que pasa por el
    // MISMO _cobrarDesdeBuscar → pagoDialogo: ahí el aviso
    // salta antes de cobrar. Eso es lo que se verifica.
    final toques = ContadorToques();
    await _preparar(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const BuscarScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.byType(TextField));
    await toques.campo(
        tester, find.byType(TextField).first, 'Pausa Jornada');
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.text('Pausa Jornada'));
    expect(find.byType(BotonCobroRapidoFila), findsNothing,
        reason: 'guarda D-4: en pausa, el Directorio no ofrece '
            'cobro rápido (sin acción fantasma)');
    // El camino de cobro que el Directorio SÍ deja al
    // congelado es el DESLIZE de la fila («Desliza una fila:
    // → Cobrar mes», Dismissible startToEnd → _cobrarDesde
    // Buscar → pagoDialogo): el aviso salta antes de cobrar.
    toques.n++;
    // El gesto va sobre el Dismissible de la fila (su clave
    // es buscar_<id>): arrastrar desde el texto no siempre
    // engancha el área deslizable completa.
    await tester.fling(
        find.byKey(const ValueKey('buscar_20')),
        const Offset(420, 0),
        1200);
    await tester.pump(const Duration(milliseconds: 300));
    await jornadaDrenar(tester, vueltas: 6);
    await _esperarAvisoYCancelar(tester, toques);
    // ignore: avoid_print
    print('S-12c toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });

  testWidgets('S-12d · Dock «Cobrar» de la principal → pantalla '
      'Cobrar → «Pagar»: aviso previo y cancelar no cobra',
      (tester) async {
    final toques = ContadorToques();
    await _preparar(tester);
    await jornadaMontarHome(tester);
    await jornadaEsperar(
        tester, find.byKey(const ValueKey('dock-cobrar')));
    await toques.tap(tester, find.byKey(const ValueKey('dock-cobrar')));
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.byType(TextField));
    await toques.campo(
        tester, find.byType(TextField).first, 'Pausa Jornada');
    await jornadaDrenar(tester, vueltas: 8);
    await jornadaEsperar(tester, find.text('Pagar'));
    await toques.tap(tester, find.text('Pagar').first);
    await _esperarAvisoYCancelar(tester, toques);
    // ignore: avoid_print
    print('S-12d toques: ${toques.n}');
    await jornadaCerrarCascara(tester);
  });
}
