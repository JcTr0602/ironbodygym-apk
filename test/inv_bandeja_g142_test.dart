/// 1.42 INV-BANDEJA-G142 — bandeja de reportes Plus:
/// diseño D3/D4/D8/HD4/HD5/ND8 + dinero e integridad del
/// consolidado F2/X3/F3/X5/X2/F23.
///
/// - F3/X5: «1,000» vale mil (parser de dinero tecleado) y
///   un descuadre grave pide segunda confirmación.
/// - F2/X3: pendientes() y vencidos() paginan hasta agotar.
/// - F23: un id dañado no encola decisión alguna.
/// - D3: orden por ventana que se acaba + «quedan X h».
/// - HD4: cotización vencida y precio cambiado:
///   «Reportado: X · Vigente: Y» y «Confirmar por Y CUP».
/// - HD5/X2: invitado ya cliente: «Confirmar residual» +
///   «Ver cliente ›».
/// - D8/ND8: la tarjeta decidida sale; «Bandeja limpia»
///   con el total de hoy y «Decidido hoy (N)».
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/config_precios_bancarios.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/reportes_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

ReportePlus _reporte({
  String id = '1',
  String invitadoId = 'inv-1',
  String nombre = 'Ana',
  double monto = 1000,
  int meses = 1,
  DateTime? creadoEn,
  DateTime? resueltoEn,
  String? estado,
}) =>
    ReportePlus(
      id: id,
      invitadoId: invitadoId,
      nombre: nombre,
      telefono: '58190000',
      monto: monto,
      referencia: 'REF$id',
      banco: 'BANDEC',
      movilOrigen: '',
      meses: meses,
      creadoEn: creadoEn,
      resueltoEn: resueltoEn,
      estado: estado,
    );

Map<String, dynamic> _fila({
  required int id,
  required String nombre,
  required int monto,
  int meses = 1,
  Duration edad = const Duration(minutes: 5),
  String? invitadoId,
}) {
  return {
    'id': id,
    'invitado_id': invitadoId ?? 'inv-$id',
    'nombre': nombre,
    'telefono': '58190000',
    'monto_cup': monto,
    'referencia': 'REF$id',
    'banco': 'BANDEC',
    'meses': meses,
    'dias': meses * 30,
    'creado_en': ahoraHabana().subtract(edad).toUtc().toIso8601String(),
  };
}

/// Servicio falso consciente del estado pedido.
PlusReportesService _svc({
  List<Map<String, dynamic>> pendientes = const [],
  List<Map<String, dynamic>> confirmados = const [],
  List<Map<String, dynamic>> rechazados = const [],
}) =>
    PlusReportesService(rpc: (nombre, params) async {
      return switch (params?['p_estado']) {
        'confirmado' => confirmados,
        'rechazado' => rechazados,
        'vencido' => const [],
        _ => pendientes,
      };
    });

Future<bool> _esperarTexto(WidgetTester tester, String texto,
    {int intentos = 16}) async {
  for (var i = 0; i < intentos; i++) {
    if (find.textContaining(texto).evaluate().isNotEmpty) return true;
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return find.textContaining(texto).evaluate().isNotEmpty;
}

Future<void> _abrirBandeja(
  WidgetTester tester,
  ReportesPlusScreen pantalla,
) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: pantalla));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('F3/X5 - parsearMontoTeclado', () {
    test('1,000 vale mil, no uno', () {
      expect(parsearMontoTeclado('1,000'), 1000);
      expect(parsearMontoTeclado('1.000'), 1000);
      expect(parsearMontoTeclado('10,000'), 10000);
      expect(parsearMontoTeclado('1,000,000'), 1000000);
    });
    test('decimales de verdad siguen siendo decimales', () {
      expect(parsearMontoTeclado('1,50'), 1.5);
      expect(parsearMontoTeclado('1.5'), 1.5);
      expect(parsearMontoTeclado('0,500'), 0.5);
      expect(parsearMontoTeclado('320,25'), 320.25);
    });
    test('ambos separadores: el último es el decimal', () {
      expect(parsearMontoTeclado('1.000,50'), 1000.5);
      expect(parsearMontoTeclado('1,000.50'), 1000.5);
    });
    test('formas raras = inválido visible', () {
      expect(parsearMontoTeclado(''), isNull);
      expect(parsearMontoTeclado('abc'), isNull);
      expect(parsearMontoTeclado('12,34,56'), isNull);
      expect(parsearMontoTeclado('Infinity'), isNull);
      expect(parsearMontoTeclado('NaN'), isNull);
      expect(parsearMontoTeclado('1000'), 1000);
    });
    test('X5: los precios de Administración usan el mismo '
        'parser', () {
      final ctrls = {
        for (final (clave, _) in clavesMontoConfig)
          clave: TextEditingController(),
      };
      ctrls['precio_app_plus']!.text = '1,000';
      final r = parsearCambiosMontosConErrores(ctrls);
      expect(r.errores, isEmpty);
      expect(r.cambios['precio_app_plus'], 1000,
          reason: 'teclear 1,000 en el precio del Plus ya no '
              'lo fija en 1 CUP');
      expect(parsearCambiosMontos(ctrls)['precio_app_plus'], 1000);
      for (final c in ctrls.values) {
        c.dispose();
      }
    });
  });

  group('F3 - descuadre grave', () {
    test('fuera de la banda mitad/doble es grave; dentro, '
        'no', () {
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 100),
          isTrue);
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 2500),
          isTrue);
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 900),
          isFalse);
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 1000),
          isFalse);
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: null),
          isFalse);
    });
  });

  group('D3 - ventana y orden', () {
    final ahora = DateTime(2026, 12, 1, 12);
    test('quedan X h / min / ventana cerrada', () {
      expect(
          textoQuedanParaDecidirPlus(
              creadoEn: ahora.subtract(const Duration(hours: 3)),
              ahora: ahora),
          'quedan 21 h para decidir');
      expect(
          textoQuedanParaDecidirPlus(
              creadoEn: ahora.subtract(
                  const Duration(hours: 23, minutes: 30)),
              ahora: ahora),
          'quedan 30 min para decidir');
      expect(
          textoQuedanParaDecidirPlus(
              creadoEn: ahora.subtract(const Duration(hours: 25)),
              ahora: ahora),
          'la ventana de 24 h ya cerró');
      expect(textoQuedanParaDecidirPlus(creadoEn: null, ahora: ahora),
          isNull);
    });
    test('ordena por la ventana que se acaba primero', () {
      final tarde =
          _reporte(id: '2', creadoEn: ahora.subtract(const Duration(hours: 1)));
      final pronto =
          _reporte(id: '1', creadoEn: ahora.subtract(const Duration(hours: 20)));
      final sinFecha = _reporte(id: '3');
      final orden = ordenarPorVentanaPlus([tarde, sinFecha, pronto]);
      expect(orden.map((r) => r.id).toList(), ['1', '2', '3']);
    });
  });

  group('HD4 - precio vigente del paquete', () {
    test('fórmula del servidor: 12 meses con 20 por ciento '
        'de descuento', () {
      expect(precioVigentePaquetePlus(base: 1000, meses: 1), 1000);
      expect(precioVigentePaquetePlus(base: 1000, meses: 3), 3000);
      expect(precioVigentePaquetePlus(base: 1000, meses: 12), 9600);
    });
    test('solo con cotización vencida Y precio cambiado', () {
      final ahora = DateTime(2026, 12, 1, 12);
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 30)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1200),
          isTrue);
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 30)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1000),
          isFalse,
          reason: 'vencida pero al mismo precio: no es HD4');
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 2)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1200),
          isFalse,
          reason: 'reciente: la app no puede afirmar el '
              'vencimiento (F5, hueco de servidor)');
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 30)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: null),
          isFalse);
    });
  });

  group('ND8 - decididos del día', () {
    test('filtra por resueltoEn del día y ordena reciente '
        'primero', () {
      final ahora = DateTime(2026, 12, 1, 20);
      final hoyManana = _reporte(
          id: '1',
          resueltoEn: DateTime(2026, 12, 1, 9),
          creadoEn: DateTime(2026, 11, 30, 22),
          estado: 'confirmado');
      final hoyTarde = _reporte(
          id: '2',
          resueltoEn: DateTime(2026, 12, 1, 18),
          creadoEn: DateTime(2026, 12, 1, 10),
          estado: 'rechazado');
      final ayer = _reporte(
          id: '3',
          resueltoEn: DateTime(2026, 11, 30, 23),
          creadoEn: DateTime(2026, 11, 30, 20),
          estado: 'confirmado');
      final delDia = decididosDelDiaPlus([hoyManana, ayer, hoyTarde], ahora);
      expect(delDia.map((r) => r.id).toList(), ['2', '1']);
    });
  });

  group('F2/X3 - paginación del servicio', () {
    PlusReportesService paginado(List<Map<String, dynamic>> filas) =>
        PlusReportesService(rpc: (nombre, params) async {
          final desde = params?['p_desde'] as int? ?? 0;
          final limite = params?['p_limite'] as int? ?? 100;
          if (desde >= filas.length) return const [];
          final fin =
              (desde + limite) > filas.length ? filas.length : desde + limite;
          return filas.sublist(desde, fin);
        });

    test('F2: pendientes() llega a los 250, sin corte en 100',
        () async {
      final filas = [
        for (var i = 1; i <= 250; i++)
          _fila(id: i, nombre: 'Inv $i', monto: 1000),
      ];
      final lista = await paginado(filas).pendientes();
      expect(lista.length, 250);
    });

    test('X3: vencidos() trae todas las páginas y los '
        'recientes se encuentran entre los más nuevos',
        () async {
      final viejos = [
        for (var i = 1; i <= 150; i++)
          _fila(id: i, nombre: 'Viejo $i', monto: 1000, edad: const Duration(days: 40)),
      ];
      final reciente = _fila(
          id: 999, nombre: 'Reciente', monto: 1000, edad: const Duration(days: 2));
      final svc = paginado([...viejos, reciente]);
      final todos = await svc.vencidos();
      expect(todos.length, 151);
      final recientes = vencidosRecientesPlus(todos, ahoraHabana());
      expect(recientes.map((r) => r.id).toList(), ['999'],
          reason: 'con 150 vencidos viejos delante, el '
              'reciente ya no queda fuera de la primera página');
    });

    test('rechazados() existe y parsea (ND8)', () async {
      final svc = paginado([_fila(id: 7, nombre: 'Rech', monto: 500)]);
      // paginado() no distingue estado; rechazados usa el
      // mismo núcleo paginado.
      final lista = await svc.rechazados();
      expect(lista.map((r) => r.id).toList(), ['7']);
    });
  });

  group('F23 - identificador dañado', () {
    test('idReportePlusValido', () {
      expect(idReportePlusValido('31'), isTrue);
      expect(idReportePlusValido('abc'), isFalse);
      expect(idReportePlusValido('0'), isFalse);
      expect(idReportePlusValido(''), isFalse);
      expect(idReportePlusValido('-4'), isFalse);
    });

    test('encolarDecisionPlus no encola nada con id dañado',
        () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
      await expectLater(
        encolarDecisionPlus(
          LocalDb.instance,
          reporte: _reporte(id: 'abc'),
          confirmar: true,
          opUuid: 'uuid-f23',
        ),
        throwsArgumentError,
      );
      final ops = await LocalDb.instance.pendingOps();
      expect(
          ops.where((o) =>
              o['tipo'] == kTipoOpConfirmarPlus ||
              o['tipo'] == kTipoOpRechazarPlus),
          isEmpty,
          reason: 'la decisión dañada no viaja al servidor');
    });
  });

  group('pantalla', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    });

    setUp(() async {
      // BD vacía REAL por test: sin borrar el archivo, las
      // ops encoladas por un test bloquean las tarjetas del
      // siguiente (mismo reporte_id en _conOpPendiente).
      final dir = await getDatabasesPath();
      try {
        await File(p.join(dir, 'ironbody.db')).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    testWidgets('F2: la cabecera dice el total de pendientes',
        (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 1, nombre: 'Ana', monto: 1000),
              _fila(id: 2, nombre: 'Beto', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, '2 reportes por decidir'),
          isTrue);
    });

    testWidgets('D3: la tarjeta dice cuánto queda para '
        'decidir', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(
                  id: 1,
                  nombre: 'Ana',
                  monto: 1000,
                  // 2 h 30: quedan 21 h y media — el rótulo
                  // «21 h» tiene margen de sobra contra el
                  // tiempo que el test tarda en pintar.
                  edad: const Duration(hours: 2, minutes: 30)),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'quedan 21 h para decidir'),
          isTrue);
    });

    testWidgets('HD5/X2: un reporte de quien ya es cliente '
        'baja Confirmar a «Confirmar residual» y ofrece '
        '«Ver cliente»', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 5, nombre: 'Osniel', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {'inv-5': 77},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Confirmar residual'), isTrue);
      expect(find.text('Ver cliente ›'), findsOneWidget);
      expect(find.text('Confirmar'), findsNothing,
          reason: 'el gesto primario de compra nueva ya no '
              'existe en esta tarjeta');
      expect(find.textContaining('Ya es cliente'), findsOneWidget);
    });

    testWidgets('F23: un reporte con id dañado no ofrece '
        'botones de decisión', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: PlusReportesService(rpc: (n, params) async {
              if (params?['p_estado'] != 'pendiente') return const [];
              return [
                {
                  'id': 'abc',
                  'invitado_id': 'inv-x',
                  'nombre': 'Dañado',
                  'telefono': '58190000',
                  'monto_cup': 1000,
                  'referencia': 'REFX',
                  'meses': 1,
                  'creado_en': ahoraHabana()
                      .subtract(const Duration(minutes: 5))
                      .toUtc()
                      .toIso8601String(),
                },
              ];
            }),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'identificador dañado'),
          isTrue);
      expect(find.text('Confirmar'), findsNothing);
      expect(find.text('Rechazar'), findsNothing);
    });

    testWidgets('HD4: cotización vencida y precio cambiado: '
        'la tarjeta enseña ambos precios y el botón confirma '
        'por el vigente', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(
                  id: 8,
                  nombre: 'Leidis',
                  monto: 1000,
                  edad: const Duration(hours: 30)),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1200,
          ));
      expect(
          await _esperarTexto(
              tester, 'Reportado: 1.000 · Vigente: 1.200'),
          isTrue);
      expect(find.text('Confirmar por 1.200 CUP'), findsOneWidget);
      // El diálogo nace en el vigente y su checkbox lo dice.
      await tester.tap(find.text('Confirmar por 1.200 CUP'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      expect(
          find.text('Confirmo de todos modos, al precio vigente'),
          findsOneWidget);
      final campo = tester.widget<TextField>(find.byType(TextField));
      expect(campo.controller?.text, '1200');
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    });

    testWidgets('D4: el reporte destacado abre con el borde '
        'de marca', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 1, nombre: 'Ana', monto: 1000),
              _fila(
                  id: 2,
                  nombre: 'Beto',
                  monto: 1000,
                  edad: const Duration(minutes: 1)),
            ]),
            esDueno: true,
            reporteDestacadoId: '2',
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Beto'), isTrue);
      final tarjeta = tester.widget<Tarjeta>(find.ancestor(
          of: find.text('Beto'), matching: find.byType(Tarjeta)));
      expect(tarjeta.colorBorde, AppColores.naranja,
          reason: 'la tarjeta destino abre resaltada unos '
              'segundos');
      // Dejar morir el temporizador del resaltado.
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('D8+ND8: al confirmar, la tarjeta sale sin '
        'recargar, la siguiente queda y el pie dice '
        '«Decidido hoy (1)»', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(
                  id: 1,
                  nombre: 'Ana',
                  monto: 1000,
                  edad: const Duration(hours: 2)),
              _fila(id: 2, nombre: 'Beto', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Ana'), isTrue);
      // Ana va primero (su ventana cierra antes, D3).
      await tester.tap(find.text('Confirmar').first);
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.tap(find.text('Confirmar').last);
      expect(await _esperarTexto(tester, 'Decidido hoy (1)'), isTrue);
      expect(find.text('Ana'), findsNothing,
          reason: 'la tarjeta decidida salió de la bandeja');
      expect(find.text('Beto'), findsOneWidget,
          reason: 'la siguiente tarjeta quedó en su lugar');
      // La hoja de decididos nombra la decisión y su estado.
      await tester.tap(find.text('Decidido hoy (1)'));
      expect(await _esperarTexto(tester, 'Confirmado · en camino'),
          isTrue);
    });

    testWidgets('D8: al vaciar la bandeja, «Bandeja limpia» '
        'con el total confirmado hoy', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 1, nombre: 'Ana', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Ana'), isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.tap(find.text('Confirmar').last);
      expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
      expect(
          find.text('Confirmado hoy: 1.000 CUP'), findsOneWidget);
    });

    testWidgets('F3: teclear 1,000 en el diálogo confirma '
        'mil (la op viaja con 1000, no con 1)', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 3, nombre: 'Coco', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Coco'), isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.enterText(find.byType(TextField), '1,000');
      await tester.pump();
      await tester.tap(find.text('Confirmar').last);
      expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        final deConfirmacion = ops.where(
            (o) => o['tipo'] == kTipoOpConfirmarPlus).toList();
        expect(deConfirmacion.length, 1);
        final pl = deConfirmacion.single['payload'];
        final mapa = pl is Map
            ? Map<String, dynamic>.from(pl)
            : Map<String, dynamic>.from(
                jsonDecode(pl as String) as Map);
        expect(mapa['monto_cup'], 1000,
            reason: '«1,000» tecleado vale mil en la op');
      });
    });

    testWidgets('F3: un descuadre grave pide segunda '
        'confirmación antes de encolar', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 4, nombre: 'Dario', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Dario'), isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.enterText(find.byType(TextField), '100');
      await tester.pump();
      // Primer toque: NO confirma; arma la segunda.
      await tester.tap(find.text('Confirmar').last);
      await tester.pump();
      expect(find.textContaining('muy distinto del precio'),
          findsOneWidget);
      expect(find.text('Confirmar pago App Plus'), findsOneWidget,
          reason: 'el diálogo sigue abierto tras el primer '
              'toque');
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        expect(
            ops.where((o) => o['tipo'] == kTipoOpConfirmarPlus),
            isEmpty,
            reason: 'aún no se encoló nada');
      });
      // Segundo toque: confirma por 100.
      await tester.tap(find.text('Confirmar de todos modos'));
      expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        final deConfirmacion = ops.where(
            (o) => o['tipo'] == kTipoOpConfirmarPlus).toList();
        expect(deConfirmacion.length, 1);
        final pl = deConfirmacion.single['payload'];
        final mapa = pl is Map
            ? Map<String, dynamic>.from(pl)
            : Map<String, dynamic>.from(
                jsonDecode(pl as String) as Map);
        expect(mapa['monto_cup'], 100);
      });
    });
  });
}
