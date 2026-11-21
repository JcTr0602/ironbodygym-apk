/// 1.38 · Auditoría de diseño — Zona NEG (Negocio y Caja).
///
/// DES-NE-01: la vista previa de Mi Nómina no pinta las líneas
/// en cero (Comisión/Bonos/Adelantos/Deuda), como ya hace la
/// cara del dueño en nomina.dart (regla de filas en cero).
/// DES-NE-02: la banda del sello de Mi Nómina ya no repite el
/// estado de sync en prosa (la sync se dice una sola vez, en
/// el marco); el sello se queda.
/// DES-NE-03: el héroe «Dinero en la calle» de Por Cobrar no
/// se pinta con todo en cero.
/// DES-NE-04: «Caja de hoy» no pinta las filas de dinero en
/// cero del cierre ni el «(0 CUP)» del título de Pendiente.
/// DES-NE-05: el desglose del Dashboard no repite rótulos sin
/// delimitar («Por método»/«Por tipo») ni pinta filas en cero.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';
import 'package:ironbody_gym/ui/por_cobrar.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('DES-NE-01/02 · Mi Nómina sin cifras: sin líneas '
      'en cero y sin repetir la sync en la banda del sello',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaEsperar(tester, find.textContaining('NETO ESTIMADO'));
    // El sello (contenido) se queda…
    expect(find.textContaining('VISTA PREVIA EN VIVO'), findsOneWidget);
    // …pero la frescura de sync ya no se repite en la banda:
    // la dice una sola vez el marco.
    expect(find.textContaining('Última sincronización con el gym'),
        findsNothing,
        reason: 'la sync se dice una sola vez por pantalla (marco)');
    // La base y el neto son la pantalla; las líneas en cero, no.
    expect(find.text('Base'), findsOneWidget);
    expect(find.text('Comisión dosis'), findsNothing,
        reason: 'comisión en cero no se pinta (regla de ceros)');
    expect(find.text('Bonos'), findsNothing,
        reason: 'bonos en cero no se pintan (regla de ceros)');
    expect(find.text('Adelantos del mes'), findsNothing,
        reason: 'adelantos en cero no se pintan (regla de ceros)');
    expect(find.text('Deuda arrastrada'), findsNothing,
        reason: 'deuda en cero no se pinta (regla de ceros)');
    expect(tester.takeException(), isNull);
  });

  testWidgets('DES-NE-03 · Por Cobrar en cero: el héroe '
      '«Dinero en la calle» no se pinta', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PorCobrarScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    // El héroe combinado espera a que AMBAS pestañas
    // reporten su total: la de Fiados solo carga al
    // visitarla (TabBarView perezoso). Se visita y se
    // vuelve: con los dos totales en cero, la carga cierra.
    await tester.tap(find.text('Fiados'));
    await jornadaDrenar(tester, vueltas: 10);
    await tester.tap(find.text('Vencidos'));
    await jornadaDrenar(tester, vueltas: 10);
    // Las pestañas (el contenido) sí están; el cartel, no.
    expect(find.text('Vencidos'), findsOneWidget);
    expect(find.text('Fiados'), findsOneWidget);
    expect(find.text('Dinero en la calle'), findsNothing,
        reason: 'con todo en cero no hay héroe que pintar: '
            'bloque de dinero en cero fuera');
    expect(tester.takeException(), isNull);
  });

  testWidgets('DES-NE-04 · Caja de hoy sin movimientos: una '
      'línea lo dice, sin filas en «0 CUP»', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SeccionCobrosScreen(
        getCaja: () => {'efectivo': 0.0, 'transferencia': 0.0},
        getGastosHoy: () => 0,
        getPend: () => [],
        onConfirmarEntrega: ({int? trainerId, required String nombre}) async {},
        onRegistrarRecogida: (
            {int? trainerId,
            required String nombre,
            required double pendiente}) async {},
        onIr: (w) async {},
      ),
    ));
    await tester.pump();
    expect(find.text('Sin movimientos hoy todavía.'), findsOneWidget);
    expect(find.text('Neto'), findsNothing,
        reason: 'sin movimientos no hay filas de cierre en cero');
    expect(find.text('Pendiente a entregar'), findsOneWidget);
    expect(find.text('Pendiente a entregar (0 CUP)'), findsNothing,
        reason: 'el título no anuncia un cero');
    expect(tester.takeException(), isNull);
  });

  testWidgets('DES-NE-04 · Caja de hoy parcial: solo salen '
      'las filas con cifra', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SeccionCobrosScreen(
        getCaja: () => {'efectivo': 2000.0, 'transferencia': 0.0},
        getGastosHoy: () => 0,
        getPend: () => [],
        onConfirmarEntrega: ({int? trainerId, required String nombre}) async {},
        onRegistrarRecogida: (
            {int? trainerId,
            required String nombre,
            required double pendiente}) async {},
        onIr: (w) async {},
      ),
    ));
    await tester.pump();
    expect(find.text('Efectivo'), findsOneWidget);
    expect(find.text('Transferencia'), findsNothing,
        reason: 'transferencia en cero no se pinta');
    expect(find.text('Gastos'), findsNothing,
        reason: 'gastos en cero no se pintan');
    expect(find.text('Neto'), findsOneWidget,
        reason: 'con movimientos, el Neto es la cifra de la sección');
    expect(tester.takeException(), isNull);
  });

  testWidgets('DES-NE-05 · Dashboard en cero: el desglose no '
      'pinta bloques ni filas en cero', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: DashboardScreen()));
    await jornadaDrenar(tester, vueltas: 30);
    // Cargado = el héroe del mes pintado (no el esqueleto).
    await jornadaEsperar(tester, find.text('ESTE MES'));
    // La tarjeta del desglose vive bajo el pliegue: el
    // ListView es perezoso y su contenido no existe hasta
    // desplazar hasta él (arrastre manual: scrollUntilVisible
    // exige match único y el fundido de estados lo duplica).
    for (var i = 0;
        i < 24 && find.text('Balance').evaluate().isEmpty;
        i++) {
      await tester.drag(
          find.byType(ListView).first, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Balance'), findsOneWidget,
        reason: 'la tarjeta del desglose se alcanzó desplazando');
    expect(find.text('Por método'), findsNothing,
        reason: 'bloque por método entero en cero: fuera con su rótulo');
    expect(find.text('Por tipo'), findsNothing,
        reason: 'bloque por tipo entero en cero: fuera con su rótulo');
    expect(find.text('Suplementos'), findsNothing,
        reason: 'ninguna fila en cero del desglose se pinta');
    // El bloque Balance (el contenido que sí queda) sigue.
    expect(find.text('Balance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
