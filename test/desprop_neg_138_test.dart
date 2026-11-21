/// 1.38 · Propuestas DES de la zona NEG, aprobadas por Jc
/// el 2026-11-21 e implementadas en la rama
/// gestion-138-desprop-neg:
///
/// - DES-NE-06: el Dashboard se llama «Panel del negocio»
///   (dueño) y «Mi panel» (entrenador).
/// - DES-NE-07: en la Nómina embebida, la fila permanente
///   de dos botones sale: «Bajar cambios» es un icono y
///   «Foto del cierre» vive en la tarjeta de resumen.
/// - DES-NE-08: en el Arqueo, las puertas son una fila de
///   enlaces compactos bajo el título, no tarjetas sobre
///   la lista; «Diferencias» solo con expedientes.
/// - DES-NE-09: las cuatro secciones-puerta de Cobros son
///   filas-destino de la anatomía común (FilaModuloPanel).
/// - DES-NE-10: en el detalle del entrenador, el nombre
///   no se repite en la cabecera del cuerpo y «Estado de
///   entrega» solo sale si hubo cobros en el período.
/// - DES-NE-11: en la Comparativa mensual, la métrica en
///   cero en ambos meses se pliega a una línea y la
///   tarjeta es la de la casa.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';
import 'package:ironbody_gym/ui/arqueo.dart';
import 'package:ironbody_gym/ui/comparativa_mensual.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/detalle_entrenador.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:ironbody_gym/ui/panel_modulos.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('DES-NE-06 · el panel se llama «Panel del '
      'negocio» al dueño y «Mi panel» al entrenador',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: DashboardScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Panel del negocio'), findsOneWidget);
    expect(find.text('Dashboard'), findsNothing);
    expect(tester.takeException(), isNull);

    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.pumpWidget(
        const MaterialApp(home: DashboardScreen()));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Mi panel'), findsOneWidget);
    expect(find.text('Mi dashboard'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-NE-07 · Nómina embebida: sin fila de botones; '
      'icono de bajar y foto en el resumen', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: NominaScreen(embebida: true)));
    await jornadaDrenar(tester, vueltas: 14);

    // La fila permanente de OutlinedButton ya no existe.
    expect(
        find.widgetWithText(OutlinedButton, 'Foto del cierre'),
        findsNothing);
    expect(
        find.widgetWithText(OutlinedButton, 'Bajar cambios'),
        findsNothing);
    // «Bajar cambios» vive como icono con su tooltip.
    expect(find.byTooltip('Bajar cambios'), findsOneWidget);
    // «Foto del cierre» vive en la tarjeta de resumen.
    await tester.scrollUntilVisible(
        find.text('Foto del cierre'), 160,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    expect(
        find.ancestor(
            of: find.text('Foto del cierre'),
            matching: find.byType(Tarjeta)),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-NE-08 · Arqueo: puertas como enlaces compactos, '
      'sin tarjeta sobre la lista', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: ArqueoScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    final liquidaciones = find.text('Últimas liquidaciones');
    expect(liquidaciones, findsOneWidget);
    // Ya no es una tarjeta-puerta sobre la lista.
    expect(
        find.ancestor(
            of: liquidaciones, matching: find.byType(Tarjeta)),
        findsNothing);
    // Sin expedientes abiertos, «Diferencias» no se pinta.
    expect(find.text('Diferencias de caja'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-NE-09 · Cobros: las cuatro puertas son filas '
      'de la anatomía común', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: SeccionCobrosScreen(
        getCaja: () => {'efectivo': 0.0, 'transferencia': 0.0},
        getGastosHoy: () => 0,
        getPend: () => [],
        onConfirmarEntrega: (
            {int? trainerId, required String nombre}) async {},
        onRegistrarRecogida: (
            {int? trainerId,
            required String nombre,
            required double pendiente}) async {},
        onIr: (w) async {},
      ),
    ));
    await jornadaDrenar(tester, vueltas: 12);

    // Los botones a ancho completo de las secciones salen.
    expect(find.text('Abrir arqueo del día'), findsNothing);
    expect(find.text('Ver nómina'), findsNothing);
    expect(find.text('Ver vencidos por cobrar'), findsNothing);
    expect(find.text('Ver historial por entrenador'),
        findsNothing);
    // Y las filas-destino están, con sus títulos.
    expect(find.byType(FilaModuloPanel), findsNWidgets(4));
    for (final t in [
      'Arqueo del día',
      'Nómina del mes',
      'Vencidos por cobrar',
      'Historial por entrenador',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-NE-10 · detalle del entrenador: el nombre no '
      'se repite y sin cobros no hay «Estado de entrega»',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: DetalleEntrenadorScreen(nombre: 'Gabriel')));
    await jornadaDrenar(tester, vueltas: 12);

    // El nombre aparece una sola vez: el AppBar.
    expect(find.text('Gabriel'), findsOneWidget);
    // La cabecera del cuerpo dice rol y período.
    expect(find.text('Entrenador'), findsOneWidget);
    // Sin cobros en el período, la sección no se pinta.
    expect(find.text('Estado de entrega'), findsNothing);
    expect(find.textContaining('Entregado:'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-NE-11 · Comparativa: lo que está en cero en '
      'ambos meses se pliega a una línea', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: ComparativaMensual()));
    await jornadaDrenar(tester, vueltas: 14);

    // En la BD de prueba no hay suplementos en ningún mes:
    // su métrica es una línea, no una tarjeta en cero.
    expect(find.text('Sin suplementos en ambos meses'),
        findsOneWidget);
    // Ninguna tarjeta es un Card crudo.
    expect(find.byType(Card), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
