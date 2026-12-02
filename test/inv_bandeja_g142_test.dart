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
    test('D-04 (Yunque): más de 3 dígitos tras un separador '
        'único ya no colapsa en silencio', () {
      expect(parsearMontoTeclado('1,0000'), isNull,
          reason: 'antes devolvía 1,0: un monto tecleado mal '
              'pasaba por válido');
      expect(parsearMontoTeclado('1.0000'), isNull);
      // Lo fijado por F3/X5 se respeta: 3 decimales como
      // decimal («0,500» = 0,5) y los miles de siempre.
      expect(parsearMontoTeclado('0,500'), 0.5);
      expect(parsearMontoTeclado('1,000'), 1000);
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

    // Panel Neon 1.42 (P3-H5): bordes del parser que la
    // suite no ejercía — el cero, los negativos y los
    // espacios. El parser SOLO parsea (devuelve el número,
    // también 0 y negativos); la positividad la exige cada
    // llamador (montoConfirmacionPlusValido en la bandeja,
    // «Debe ser mayor que 0» en Administración).
    test('P3-H5: cero y negativos parsean, pero ningún '
        'validador los deja pasar', () {
      expect(parsearMontoTeclado('0'), 0);
      expect(parsearMontoTeclado('-100'), -100);
      expect(parsearMontoTeclado('-1,000'), -1000);
      expect(montoConfirmacionPlusValido(parsearMontoTeclado('0')),
          isFalse);
      expect(
          montoConfirmacionPlusValido(parsearMontoTeclado('-100')),
          isFalse);
      expect(
          montoConfirmacionPlusValido(parsearMontoTeclado('-1,000')),
          isFalse);
      expect(
          montoConfirmacionPlusValido(parsearMontoTeclado('1,000')),
          isTrue);
    });

    test('P3-H5: los espacios se normalizan (fuera y dentro)',
        () {
      expect(parsearMontoTeclado(' 1,000 '), 1000);
      expect(parsearMontoTeclado('1 000'), 1000);
      expect(parsearMontoTeclado('   '), isNull);
    });

    test('P3-H5/X5: Administración marca error en texto '
        'inválido, en cero y en negativos — sin cambio', () {
      final ctrls = {
        for (final (clave, _) in clavesMontoConfig)
          clave: TextEditingController(),
      };
      ctrls['precio_app_plus']!.text = 'abc';
      var r = parsearCambiosMontosConErrores(ctrls);
      expect(r.errores['precio_app_plus'], 'Escribe un importe válido');
      expect(r.cambios.containsKey('precio_app_plus'), isFalse);
      ctrls['precio_app_plus']!.text = '0';
      r = parsearCambiosMontosConErrores(ctrls);
      expect(r.errores['precio_app_plus'], 'Debe ser mayor que 0');
      expect(r.cambios.containsKey('precio_app_plus'), isFalse);
      ctrls['precio_app_plus']!.text = '-100';
      r = parsearCambiosMontosConErrores(ctrls);
      expect(r.errores['precio_app_plus'], 'Debe ser mayor que 0');
      expect(r.cambios.containsKey('precio_app_plus'), isFalse);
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

    // Panel Neon 1.42 (P3-H5): los bordes EXACTOS de la
    // banda [½, 2×] — dentro de la banda (bordes incluidos)
    // no es grave; un peso fuera, sí. Si alguien mueve un
    // < a <= en la banda, este test lo caza.
    test('P3-H5: bordes exactos de la banda mitad/doble', () {
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 500),
          isFalse,
          reason: 'justo la mitad: dentro de la banda');
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 499),
          isTrue,
          reason: 'un peso bajo la mitad: grave');
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 2000),
          isFalse,
          reason: 'justo el doble: dentro de la banda');
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 2001),
          isTrue,
          reason: 'un peso sobre el doble: grave');
      expect(
          descuadreMontoPlusGrave(montoReportado: 1000, montoEditado: 0),
          isTrue,
          reason: 'cero contra mil: descuadre total, grave '
              '(el diálogo además lo bloquea por inválido)');
    });

    test('P3-H5: reportado en cero o ausente no explota', () {
      expect(
          descuadreMontoPlusGrave(montoReportado: 0, montoEditado: 100),
          isTrue,
          reason: 'contra un reportado de 0, todo positivo '
              'queda fuera de la banda: pide segunda '
              'confirmación (dirección segura)');
      expect(
          descuadreMontoPlusGrave(montoReportado: 0, montoEditado: 0),
          isFalse,
          reason: 'sin descuadre no hay gravedad');
      expect(
          descuadreMontoPlusGrave(montoReportado: 0, montoEditado: null),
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

  group('B-02 (Yunque) - la cotización real de la RPC manda', () {
    final ahora = DateTime(2026, 12, 1, 12);

    ReportePlus conCotizacion({
      DateTime? creadoEn,
      DateTime? expiraEn,
      bool vencida = false,
    }) =>
        ReportePlus(
          id: '7',
          invitadoId: 'inv-7',
          nombre: 'Beto',
          telefono: '58190000',
          monto: 1000,
          referencia: 'REF7',
          banco: 'BANDEC',
          movilOrigen: '',
          creadoEn: creadoEn,
          cotizacionExpiraEn: expiraEn,
          cotizacionVencidaServidor: vencida,
        );

    test('fromJson parsea los campos de la cotización (F5)',
        () {
      final r = ReportePlus.fromJson(const {
        'id': 7,
        'invitado_id': 'inv-7',
        'nombre': 'Beto',
        'monto_cup': 1000,
        'creado_en': '2026-12-01T10:00:00Z',
        'cotizacion_expira_en': '2026-12-01T11:00:00Z',
        'cotizacion_estado': 'vencida',
        'cotizacion_vencida': true,
      });
      expect(r, isNotNull);
      expect(r!.cotizacionExpiraEn, isNotNull);
      expect(r.cotizacionEstado, 'vencida');
      expect(r.cotizacionVencidaServidor, isTrue);
      // Sin los campos (respuesta anterior), todo cae al
      // comportamiento histórico.
      final viejo = ReportePlus.fromJson(const {
        'id': 8,
        'invitado_id': 'inv-8',
        'monto_cup': 1000,
        'creado_en': '2026-12-01T10:00:00Z',
      });
      expect(viejo!.cotizacionExpiraEn, isNull);
      expect(viejo.cotizacionVencidaServidor, isFalse);
    });

    test('la ventana entre la cotización vencida y las 24 h '
        'del reporte ya no confirma a ciegas: HD4 aplica con '
        'el veredicto del servidor', () {
      // Reporte de hace 2 h (la cota vieja decía «no se
      // puede afirmar»), cotización ya vencida según la
      // RPC y precio cambiado: HD4 debe aplicar.
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 2)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1200,
              vencidaServidor: true),
          isTrue);
      // Y con el expira_en en el pasado, igual.
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 2)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1200,
              expiraEn: ahora.subtract(const Duration(hours: 1))),
          isTrue);
      // Con el expira_en en el futuro, no.
      expect(
          cotizacionVencidaConPrecioCambiadoPlus(
              creadoEn: ahora.subtract(const Duration(hours: 2)),
              ahora: ahora,
              montoReportado: 1000,
              precioVigentePaquete: 1200,
              expiraEn: ahora.add(const Duration(hours: 3))),
          isFalse);
    });

    test('cotizacionVencidaEfectiva: manda el servidor, '
        'luego el expira_en, luego la cota', () {
      expect(
          conCotizacion(
                  creadoEn:
                      ahora.subtract(const Duration(hours: 1)),
                  vencida: true)
              .cotizacionVencidaEfectiva(ahora),
          isTrue);
      expect(
          conCotizacion(
                  creadoEn:
                      ahora.subtract(const Duration(hours: 1)),
                  expiraEn:
                      ahora.subtract(const Duration(minutes: 5)))
              .cotizacionVencidaEfectiva(ahora),
          isTrue);
      expect(
          conCotizacion(
                  creadoEn:
                      ahora.subtract(const Duration(hours: 1)),
                  expiraEn: ahora.add(const Duration(hours: 2)))
              .cotizacionVencidaEfectiva(ahora),
          isFalse);
      expect(
          conCotizacion(
                  creadoEn:
                      ahora.subtract(const Duration(hours: 25)))
              .cotizacionVencidaEfectiva(ahora),
          isTrue,
          reason: 'sin campos de la RPC, la cota de 24 h '
              'del reporte sigue afirmando');
      expect(
          conCotizacion(
                  creadoEn:
                      ahora.subtract(const Duration(hours: 2)))
              .cotizacionVencidaEfectiva(ahora),
          isFalse);
    });

    test('la ventana y el orden usan el expira_en real', () {
      final r = conCotizacion(
          creadoEn: ahora.subtract(const Duration(hours: 1)),
          expiraEn: ahora.add(const Duration(hours: 3)));
      expect(ventanaCierrePlus(r),
          ahora.add(const Duration(hours: 3)));
      expect(
          textoQuedanParaDecidirPlus(
              creadoEn: r.creadoEn,
              ahora: ahora,
              expiraEn: r.cotizacionExpiraEn),
          'quedan 3 h para decidir');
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
    // Panel Neon 1.42 (P3-H10): el mock VALIDA el contrato
    // — nombre de la RPC y p_estado de cada llamada — y
    // sirve cubos separados por estado: si pendientes(),
    // vencidos() o rechazados() pidieran el estado
    // equivocado, recibirían las filas de otro cubo (o el
    // mock explota) y el test lo caza. Las llamadas quedan
    // registradas en [llamadas] si se pasa la lista.
    PlusReportesService paginado(
      Map<String, List<Map<String, dynamic>>> cubos, {
      List<({String nombre, String? estado, int desde})>? llamadas,
      bool Function(int desde)? fallarEnPagina,
    }) =>
        PlusReportesService(rpc: (nombre, params) async {
          if (nombre != kRpcListarReportesPlus) {
            throw StateError('RPC inesperada: $nombre');
          }
          final estado = params?['p_estado'] as String?;
          final desde = params?['p_desde'] as int? ?? 0;
          final limite = params?['p_limite'] as int? ?? 100;
          llamadas?.add((nombre: nombre, estado: estado, desde: desde));
          if (fallarEnPagina != null && fallarEnPagina(desde)) {
            throw Exception('red caída en la página desde=$desde');
          }
          final filas = cubos[estado] ?? const [];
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
      final lista = await paginado({'pendiente': filas}).pendientes();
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
      final svc = paginado({'vencido': [...viejos, reciente]});
      final todos = await svc.vencidos();
      expect(todos.length, 151);
      final recientes = vencidosRecientesPlus(todos, ahoraHabana());
      expect(recientes.map((r) => r.id).toList(), ['999'],
          reason: 'con 150 vencidos viejos delante, el '
              'reciente ya no queda fuera de la primera página');
    });

    test('rechazados() existe y parsea (ND8)', () async {
      final svc = paginado({
        'rechazado': [_fila(id: 7, nombre: 'Rech', monto: 500)],
      });
      final lista = await svc.rechazados();
      expect(lista.map((r) => r.id).toList(), ['7']);
    });

    test('P3-H10: cada método pide SU estado a la RPC de '
        'listar (ni otro estado ni otro nombre)', () async {
      final llamadas = <({String nombre, String? estado, int desde})>[];
      final svc = paginado({
        'pendiente': [_fila(id: 1, nombre: 'Pen', monto: 100)],
        'vencido': [_fila(id: 2, nombre: 'Ven', monto: 100)],
        'confirmado': [_fila(id: 3, nombre: 'Con', monto: 100)],
        'rechazado': [_fila(id: 4, nombre: 'Rech', monto: 100)],
      }, llamadas: llamadas);
      expect((await svc.pendientes()).map((r) => r.id), ['1']);
      expect((await svc.vencidos()).map((r) => r.id), ['2']);
      expect((await svc.confirmados()).map((r) => r.id), ['3']);
      expect((await svc.rechazados()).map((r) => r.id), ['4']);
      expect(
          llamadas.map((l) => l.estado).toList(),
          ['pendiente', 'vencido', 'confirmado', 'rechazado'],
          reason: 'cada método viajó con su p_estado: un '
              'error tipográfico en el literal de un método '
              'traería las filas de otro cubo');
      expect(llamadas.every((l) => l.nombre == kRpcListarReportesPlus),
          isTrue);
    });

    test('P3-H10: página exacta (100 y 200 filas) no corta '
        'ni repite', () async {
      final cien = [
        for (var i = 1; i <= 100; i++)
          _fila(id: i, nombre: 'Inv $i', monto: 1000),
      ];
      final llamadas = <({String nombre, String? estado, int desde})>[];
      final lista =
          await paginado({'pendiente': cien}, llamadas: llamadas)
              .pendientes();
      expect(lista.length, 100);
      expect(lista.map((r) => r.id).toSet().length, 100,
          reason: 'sin duplicados al cruzar la página exacta');
      // Página llena (100) → una lectura más que vuelve
      // vacía y cierra el ciclo: la condición de parada no
      // se traga la página exacta ni se queda en bucle.
      expect(llamadas.map((l) => l.desde).toList(), [0, 100]);

      final doscientas = [
        for (var i = 1; i <= 200; i++)
          _fila(id: i, nombre: 'Inv $i', monto: 1000),
      ];
      final lista200 =
          await paginado({'pendiente': doscientas}).pendientes();
      expect(lista200.length, 200);
      expect(lista200.map((r) => r.id).toSet().length, 200);
    });

    test('P3-H10: un fallo de red en la SEGUNDA página se '
        'propaga (no hay truncado silencioso)', () async {
      final filas = [
        for (var i = 1; i <= 150; i++)
          _fila(id: i, nombre: 'Inv $i', monto: 1000),
      ];
      final svc = paginado({'pendiente': filas},
          fallarEnPagina: (desde) => desde > 0);
      await expectLater(svc.pendientes(), throwsException,
          reason: 'si la segunda página cae, el llamador se '
              'entera: la bandeja muestra su error en vez de '
              'una lista recortada que parece completa');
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

    // Panel Neon 1.42 (P3-H6): el flujo de RECHAZAR en
    // pantalla — la suite solo lo cazaba a nivel de op.
    testWidgets('P3-H6: rechazar retira la tarjeta, queda '
        'en «Decidido hoy» como rechazado y NO suma a '
        '«Confirmado hoy»', (tester) async {
      await _abrirBandeja(
          tester,
          ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(
                  id: 1,
                  nombre: 'Ana',
                  monto: 1000,
                  edad: const Duration(hours: 2)),
              _fila(id: 2, nombre: 'Beto', monto: 2000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          ));
      expect(await _esperarTexto(tester, 'Ana'), isTrue);
      // Ana va primero (su ventana cierra antes, D3).
      await tester.tap(find.text('Rechazar').first);
      expect(
          await _esperarTexto(tester, 'Rechazar reporte App Plus'),
          isTrue);
      // Sin motivo, «Rechazar» nace deshabilitado.
      final botonRechazar = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Rechazar'));
      expect(botonRechazar.onPressed, isNull,
          reason: 'el motivo es obligatorio: sin él no se '
              'puede rechazar');
      await tester.enterText(
          find.byType(TextField), 'La referencia no existe');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rechazar'));
      expect(await _esperarTexto(tester, 'Decidido hoy (1)'), isTrue);
      expect(find.text('Ana'), findsNothing,
          reason: 'la tarjeta rechazada salió de la bandeja');
      expect(find.text('Beto'), findsOneWidget);
      // La hoja de decididos lo nombra rechazado, con su monto.
      await tester.tap(find.text('Decidido hoy (1)'));
      expect(
          await _esperarTexto(tester, 'Rechazado · en camino'),
          isTrue);
      // La hoja se cierra tocando fuera (no hay botón atrás).
      await tester.tapAt(const Offset(540, 150));
      await tester.pumpAndSettle();
      // La op encolada es la de RECHAZAR, con su motivo.
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        final deRechazo =
            ops.where((o) => o['tipo'] == kTipoOpRechazarPlus).toList();
        expect(deRechazo.length, 1);
        expect(
            ops.where((o) => o['tipo'] == kTipoOpConfirmarPlus),
            isEmpty);
        final pl = deRechazo.single['payload'];
        final mapa = pl is Map
            ? Map<String, dynamic>.from(pl)
            : Map<String, dynamic>.from(
                jsonDecode(pl as String) as Map);
        expect(mapa['motivo'], 'La referencia no existe');
      });
      // Al confirmar a Beto, la bandeja se vacía y el
      // total de hoy es SOLO lo de Beto: lo rechazado no
      // suma como confirmado.
      await tester.tap(find.text('Confirmar'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.tap(find.text('Confirmar').last);
      expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
      expect(find.text('Confirmado hoy: 2.000 CUP'), findsOneWidget,
          reason: 'solo Beto (2.000): los 1.000 rechazados '
              'de Ana no entraron al total confirmado');
    });

    // Panel Neon 1.42 (P3-H6): la doble decisión offline —
    // se decide, la op queda en el teléfono y el servidor
    // AÚN devuelve el reporte como pendiente (no sincronizó):
    // al reabrir la bandeja, la tarjeta vuelve BLOQUEADA,
    // sin botones de decisión.
    testWidgets('P3-H6: al reabrir la bandeja con la '
        'decisión aún sin sincronizar, el reporte no se '
        'puede volver a decidir', (tester) async {
      ReportesPlusScreen pantalla() => ReportesPlusScreen(
            servicio: _svc(pendientes: [
              _fila(id: 1, nombre: 'Ana', monto: 1000),
            ]),
            esDueno: true,
            cargarConvertidos: () async => const {},
            cargarPrecioBasePlus: () async => 1000,
          );
      await _abrirBandeja(tester, pantalla());
      expect(await _esperarTexto(tester, 'Ana'), isTrue);
      await tester.tap(find.text('Confirmar'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      await tester.tap(find.text('Confirmar').last);
      expect(await _esperarTexto(tester, 'Bandeja limpia ✓'), isTrue);
      // Se desmonta y se reabre: el servidor (el servicio
      // falso) sigue devolviendo el reporte pendiente,
      // porque la op aún no viajó.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();
      await _abrirBandeja(tester, pantalla());
      expect(await _esperarTexto(tester, 'Ana'), isTrue,
          reason: 'el reporte reaparece (el servidor aún '
              'lo lista pendiente)');
      expect(
          find.text('Decisión encolada: se aplica al sincronizar'),
          findsOneWidget);
      expect(find.text('Confirmar'), findsNothing,
          reason: 'sin botón de confirmar: ya está decidido '
              'en este teléfono');
      expect(find.text('Rechazar'), findsNothing,
          reason: 'sin botón de rechazar: la decisión '
              'contraria tampoco cabe');
      // Y sigue habiendo UNA sola op de confirmación.
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        expect(
            ops.where((o) => o['tipo'] == kTipoOpConfirmarPlus).length,
            1);
        expect(
            ops.where((o) => o['tipo'] == kTipoOpRechazarPlus),
            isEmpty);
      });
    });

    // Panel Neon 1.42 (P3-H6): HD4 completo — sin marcar
    // la aceptación expresa, Confirmar está bloqueado; al
    // marcarla, la op viaja por el precio vigente (1200).
    testWidgets('P3-H6/HD4: sin la aceptación expresa no '
        'se confirma; al marcarla, la op viaja por 1200',
        (tester) async {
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
          await _esperarTexto(tester, 'Confirmar por 1.200 CUP'),
          isTrue);
      await tester.tap(find.text('Confirmar por 1.200 CUP'));
      expect(await _esperarTexto(tester, 'Confirmar pago App Plus'),
          isTrue);
      final boton = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirmar'));
      expect(boton.onPressed, isNull,
          reason: 'cotización vencida sin aceptación '
              'expresa: Confirmar bloqueado');
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        expect(
            ops.where((o) => o['tipo'] == kTipoOpConfirmarPlus),
            isEmpty,
            reason: 'bloqueado = nada encolado');
      });
      await tester
          .tap(find.text('Confirmo de todos modos, al precio vigente'));
      await tester.pump();
      final boton2 = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Confirmar'));
      expect(boton2.onPressed, isNotNull,
          reason: 'con la aceptación marcada, Confirmar vive');
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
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
        expect(mapa['monto_cup'], 1200,
            reason: 'la op viaja por el precio VIGENTE, no '
                'por el reportado (1000)');
      });
    });

    // Panel Neon 1.42 (P3-H5): teclear un monto inválido
    // en el diálogo deja Confirmar deshabilitado y no
    // encola op alguna.
    testWidgets('P3-H5: un monto inválido en el diálogo no '
        'se puede confirmar ni encola nada', (tester) async {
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
      for (final invalido in ['abc', '0', '-50']) {
        await tester.enterText(find.byType(TextField), invalido);
        await tester.pump();
        final boton = tester.widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirmar'));
        expect(boton.onPressed, isNull,
            reason: '«$invalido» no es un monto confirmable: '
                'el botón nace deshabilitado en vivo');
      }
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final ops = await LocalDb.instance.pendingOps();
        expect(
            ops.where((o) =>
                o['tipo'] == kTipoOpConfirmarPlus ||
                o['tipo'] == kTipoOpRechazarPlus),
            isEmpty,
            reason: 'ningún monto inválido viajó al servidor');
      });
    });
  });
}
