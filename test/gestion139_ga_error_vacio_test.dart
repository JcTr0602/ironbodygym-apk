/// Gestión 1.39 · G-A «error ≠ vacío» (carril ga-error-vacio):
/// una lectura local que falla NUNCA se pinta como vacío sano
/// ni como cero: la pantalla enseña su EstadoError con
/// Reintentar (o su aviso equivalente) y el camino feliz sigue
/// enseñando el vacío legítimo.
///
/// Técnica de la casa (patrón dinero_137_fiados): cada test
/// corre sobre BD fresca (jornadaPreparar borra el archivo),
/// así que romper una tabla con DROP solo afecta a su test.
/// El fallo se fuerza ANTES de montar la pantalla: la primera
/// lectura de su carga revienta y la bandera debe quedar viva.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/avisos.dart';
import 'package:ironbody_gym/ui/avisos_entrenador.dart';
import 'package:ironbody_gym/ui/cuentas_cobrar.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:ironbody_gym/ui/detalle_entrenador.dart';
import 'package:ironbody_gym/ui/hoja_liquidar.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';
import 'package:ironbody_gym/ui/pago_diario.dart';
import 'package:ironbody_gym/ui/por_cobrar.dart';
import 'package:ironbody_gym/ui/reporte_mensual_diarios.dart';

import 'jornada_ayudas.dart';

Future<void> _romper(WidgetTester tester, String tabla) async {
  await tester.runAsync(() async {
    final d = await LocalDb.instance.db;
    await d.execute('DROP TABLE $tabla');
  });
}

Future<void> _hastaVisible(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 240,
      scrollable: find.byType(Scrollable).first);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('G-A-20 · CuentasCobrar (vencidos)', () {
    testWidgets('camino feliz: el vacío legítimo se sigue '
        'enseñando', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: CuentasCobrarScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await _hastaVisible(tester, find.text('Sin vencidos por cobrar'));
      expect(find.text('Sin vencidos por cobrar'), findsOneWidget);
      expect(find.text('No se pudieron cargar los vencidos'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lectura rota: error con Reintentar, no el '
        'vacío sano', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'clientes');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: CuentasCobrarScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudieron cargar los vencidos'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('Sin vencidos por cobrar'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('incrustada: el padre se entera por '
        'onFalloCarga(true)', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'clientes');
      bool? fallo;
      jornadaViewport(tester);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: CuentasCobrarScreen(
                  incrustada: true,
                  onFalloCarga: (f) => fallo = f))));
      await jornadaDrenar(tester, vueltas: 10);
      expect(fallo, isTrue,
          reason: 'Por Cobrar no puede resumir «al día» si la '
              'mitad de vencidos no cargó');
      expect(find.text('No se pudieron cargar los vencidos'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('padre Por Cobrar: el resumen de vencidos '
        'dice que no se pudo cargar', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'clientes');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: PorCobrarScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.textContaining('Vencidos no se pudo cargar'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-50 · Avisos (ajustes del entrenador)', () {
    testWidgets('camino feliz: sin banda e interruptores '
        'activos', (tester) async {
      await jornadaPreparar(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: AvisosScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.textContaining('No se pudieron leer tus avisos'),
          findsNothing);
      final sw = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile).first);
      expect(sw.onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('meta rota: banda visible e interruptores '
        'deshabilitados', (tester) async {
      await jornadaPreparar(tester);
      await _romper(tester, 'meta');
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: AvisosScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.textContaining('No se pudieron leer tus avisos'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      final sw = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile).first);
      expect(sw.onChanged, isNull,
          reason: 'con la lectura rota, tocar un interruptor '
              'guardaría sobre defaults que no son los reales');
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-49 · Avisos del entrenador (dueño)', () {
    testWidgets('camino feliz: «No hay avisos.»', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: AvisosEntrenadorScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No hay avisos.'), findsOneWidget);
      expect(find.text('No se pudieron cargar los avisos'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('espejo roto: error, no «No hay avisos.»',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'avisos_entrenadores');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: AvisosEntrenadorScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudieron cargar los avisos'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.text('No hay avisos.'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-46 · Reporte mensual de diarios', () {
    testWidgets('camino feliz: sin error de carga', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: ReporteMensualDiariosScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudo cargar el reporte'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('espejo roto: EstadoError, no el mes en cero',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'pagos_diarios');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: ReporteMensualDiariosScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudo cargar el reporte'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-23 · Pago diario (registrados hoy)', () {
    testWidgets('camino feliz: «Nada registrado hoy todavía»',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: PagoDiarioScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await _hastaVisible(
          tester, find.text('Nada registrado hoy todavía'));
      expect(find.text('Nada registrado hoy todavía'), findsOneWidget);
      expect(find.text('No se pudieron cargar los de hoy'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('espejo roto: error, no el vacío de hoy',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'pagos_diarios');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: PagoDiarioScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await _hastaVisible(
          tester, find.text('No se pudieron cargar los de hoy'));
      expect(find.text('No se pudieron cargar los de hoy'),
          findsOneWidget);
      expect(find.text('Nada registrado hoy todavía'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-21 · Hoja de liquidar arqueo', () {
    Future<void> abrirHoja(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Builder(
                  builder: (ctx) => Center(
                          child: TextButton(
                        onPressed: () =>
                            showModalBottomSheet<void>(
                          context: ctx,
                          builder: (_) => const HojaLiquidar(
                              telegramId: 111, nombre: 'Duany'),
                        ),
                        child: const Text('abrir'),
                      ))))));
      await tester.tap(find.text('abrir'));
      await tester.pump();
      await jornadaDrenar(tester, vueltas: 10);
    }

    testWidgets('camino feliz: «Pendiente confirmado» en cero',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await abrirHoja(tester);
      expect(find.textContaining('Pendiente confirmado'),
          findsOneWidget);
      expect(find.text('No se pudo cargar la liquidación'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lectura rota: error, no un pendiente en cero',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'pagos');
      jornadaViewport(tester);
      await abrirHoja(tester);
      expect(find.text('No se pudo cargar la liquidación'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(find.textContaining('Pendiente confirmado'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-28 · Detalle del entrenador', () {
    testWidgets('camino feliz: sin error de carga', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(
          home: DetalleEntrenadorScreen(
              nombre: 'Gabriel', telegramId: 1403501391)));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudo cargar el detalle'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tabla de pagos rota: EstadoError en el cuerpo',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'pagos');
      jornadaViewport(tester);
      await tester.pumpWidget(const MaterialApp(
          home: DetalleEntrenadorScreen(
              nombre: 'Gabriel', telegramId: 1403501391)));
      await jornadaDrenar(tester, vueltas: 10);
      expect(find.text('No se pudo cargar el detalle'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-30 · Mi nómina (solicitudes)', () {
    testWidgets('camino feliz: «Ninguna solicitud pendiente.»',
        (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: MiNominaScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await _hastaVisible(
          tester, find.text('Ninguna solicitud pendiente.'));
      expect(find.text('Ninguna solicitud pendiente.'),
          findsOneWidget);
      expect(find.text('No se pudieron leer tus solicitudes.'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('espejo de solicitudes roto: la sección lo '
        'dice, no finge que no hay ninguna', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await _romper(tester, 'solicitudes_adelanto');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: MiNominaScreen()));
      await jornadaDrenar(tester, vueltas: 10);
      await _hastaVisible(
          tester, find.text('No se pudieron leer tus solicitudes.'));
      expect(find.text('No se pudieron leer tus solicitudes.'),
          findsOneWidget);
      expect(find.text('Ninguna solicitud pendiente.'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('G-A-01 · Panel del negocio (dashboard del dueño)', () {
    testWidgets('camino feliz: sin banner de fallo', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: DashboardScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      expect(find.textContaining('No se pudo actualizar el panel'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un solo grupo roto: el banner aparece '
        '(nº 84)', (tester) async {
      // Solo muere el grupo de clientes: gastosDelMes vive en
      // ese grupo (Future.wait) y la foto de ingresos no lee
      // la tabla gastos. (Romper «clientes» no sirve como
      // palanca parcial: la foto también la lee vía
      // idsCuentasCasa y morirían los dos grupos.)
      // 1.39 (G10-05, nº 84 — adjudicación de la oleada, que
      // sustituye la lectura original de G-A-01): basta que
      // caiga CUALQUIER grupo para declarar el fallo: con solo
      // el grupo de clientes caído, el panel pintaba 0 activos
      // y 0 gastos (inflando la utilidad) como si fuera verdad.
      // Los datos del grupo sano se siguen enseñando, pero con
      // el banner y su Reintentar encima.
      // Zona vigilada: la lectura rota también escapa por una
      // vía asíncrona sin red del panel (preexistente; las
      // redes por grupo de _cargar sí la contienen) y el marco
      // de tests la daría por fallo del caso. El test recoge
      // ese escape y exige que sea exactamente el fallo
      // inyectado.
      final fugados = <Object>[];
      await runZonedGuarded(() async {
        await jornadaPreparar(tester);
        await jornadaSesionDueno(tester);
        await _romper(tester, 'gastos');
        jornadaViewport(tester);
        await tester.pumpWidget(
            const MaterialApp(home: DashboardScreen()));
        await jornadaDrenar(tester, vueltas: 12);
      }, (e, _) => fugados.add(e));
      await jornadaDrenar(tester, vueltas: 4);
      expect(find.textContaining('No se pudo actualizar el panel'),
          findsOneWidget,
          reason: 'nº 84: un solo grupo caído ya es fallo '
              'declarado, no ceros silenciosos');
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
      for (final e in fugados) {
        expect('$e', contains('gastos'),
            reason: 'el único error que puede escapar es el '
                'fallo inyectado de la tabla gastos');
      }
    });

    testWidgets('ambos grupos rotos: el banner del dueño '
        'aparece', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await _romper(tester, 'clientes');
      await _romper(tester, 'pagos');
      jornadaViewport(tester);
      await tester.pumpWidget(
          const MaterialApp(home: DashboardScreen()));
      await jornadaDrenar(tester, vueltas: 12);
      expect(find.textContaining('No se pudo actualizar el panel'),
          findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
