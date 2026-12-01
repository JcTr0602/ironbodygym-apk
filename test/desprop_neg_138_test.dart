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
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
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
      'foto y bajar como iconos con tooltip', (tester) async {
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
    // 1.41 (integración): con el hub nuevo, «Foto del
    // cierre» también vive como icono con tooltip en la
    // barra de la pantalla (antes era un botón con texto
    // dentro de la tarjeta de resumen): el contrato —
    // sin fila de botones, acciones como iconos — se
    // fija sobre su nueva forma.
    expect(find.byTooltip('Foto del cierre'), findsOneWidget);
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
      'DES-NE-09 · Cobros: las cinco puertas son filas '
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
    // 1.41 (integración): la sección suma la QUINTA fila
    // — «Historial de liquidaciones» (adjudicación A2 de
    // nómina: el historial no se orfana; también vive en
    // Administración) — con la misma anatomía común.
    expect(find.byType(FilaModuloPanel), findsNWidgets(5));
    for (final t in [
      'Arqueo del día',
      'Nómina del mes',
      'Vencidos por cobrar',
      'Historial por entrenador',
      'Historial de liquidaciones',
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

  testWidgets(
      'ARGON-RESTO-C (C2) · «Clientes que pagaron»: el '
      'total del mes anterior es el mes COMPLETO',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // Un pago del mes anterior DESPUÉS del corte MTD
    // (el día de hoy + 2, sin salir de ese mes): el
    // cliente cuenta en el mes completo pero no al
    // corte. Este mes no paga nadie.
    final hoy = ahoraHabana();
    final mesAnt = hoy.month == 1
        ? DateTime(hoy.year - 1, 12, 1)
        : DateTime(hoy.year, hoy.month - 1, 1);
    final ultimoAnt = DateTime(mesAnt.year, mesAnt.month + 1, 1)
        .subtract(const Duration(days: 1));
    var diaPago = hoy.day + 2;
    if (diaPago > ultimoAnt.day) diaPago = ultimoAnt.day;
    String dos(int n) => n.toString().padLeft(2, '0');
    final fechaPago =
        '${mesAnt.year}-${dos(mesAnt.month)}-${dos(diaPago)}';
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('pagos', 501, {
        'id': 501,
        'cliente_id': 501,
        'monto': 2000,
        'metodo': 'efectivo',
        'fecha': fechaPago,
        'registrado_por': 735772141,
      }, 1);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: ComparativaMensual()));
    await jornadaDrenar(tester, vueltas: 14);

    // La métrica NO se pliega a la línea de «sin datos»:
    // hubo un cliente que pagó el mes anterior completo.
    expect(
        find.text('Sin clientes que pagaron en ambos meses'),
        findsNothing,
        reason: 'con el total reusando el parcial MTD, la '
            'métrica se plegaba como si nadie hubiera '
            'pagado el mes anterior');
    expect(find.text('Clientes que pagaron'), findsOneWidget);
    if (diaPago > hoy.day) {
      // Y la línea del mes completo existe (total ≠
      // corte). Puede salir en más de una métrica (la
      // de pagos cuenta el mismo pago): lo que se
      // afirma es que el total va ROTULADO como mes
      // completo, no disfrazado de corte.
      expect(find.textContaining('Mes anterior completo:'),
          findsWidgets);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ARGON-RESTO-C (C3) · Arqueo a 360 dp con '
      'diferencias abiertas: los dos enlaces caben sin '
      'desbordar', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // Un expediente de diferencia ABIERTO: la puerta de
    // «Diferencias de caja» se pinta junto a la de
    // liquidaciones.
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirrorTexto(
          'diferencias_caja',
          'dif-c3',
          {
            'id': 'dif-c3',
            'estado': 'abierta',
            'fecha': '2026-11-20',
            'liquidacion_id': 'liq-c3',
          },
          1);
    });
    jornadaViewport(tester);
    // El teléfono estrecho de la casa: 360×800.
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpWidget(const MaterialApp(home: ArqueoScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    expect(find.text('Diferencias de caja'), findsOneWidget);
    final liquidaciones = find.text('Últimas liquidaciones');
    expect(liquidaciones, findsOneWidget);
    // El enlace entero queda dentro del ancho: con el
    // Row desbordaba por la derecha y se recortaba.
    final r = tester.getRect(liquidaciones);
    expect(r.right, lessThanOrEqualTo(360),
        reason: '«Últimas liquidaciones» cabe entero a '
            '360 dp (su borde derecho: ${r.right})');
    expect(tester.takeException(), isNull,
        reason: 'sin RenderFlex overflowed a 360 dp');
  });
}
