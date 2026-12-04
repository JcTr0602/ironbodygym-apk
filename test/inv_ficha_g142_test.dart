/// G142 · INV-FICHA: ficha/detalle del invitado (diseño, 16
/// piezas + señales del consolidado).
/// Puros: D15 edad, D14 URI de llamada, F18 actor, X7
/// reporte vencido, D21 monto pagado, D19 línea única sin
/// duplicados, EF1 partirLote con sumar-sobre-activo, X6
/// ventana residual +90 días.
/// Widget: EF1·HD3 botones, D20 estado estructurado, F9 sin
/// chip permanente, D17 chip de estado, EF4 Caduca sin hora,
/// EF2 sync plegado, D7·F8 reporte pendiente con monto,
/// HD10 plegado del historial, D13 sin acción de precio.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/reportes_plus.dart' as ui_rep;
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

PlusHistorialItem _h(String tipo, String fecha,
        {String? actor, double? monto, int? dias, String? motivo}) =>
    PlusHistorialItem(
      tipo: tipo,
      fecha: DateTime.parse(fecha),
      actor: actor,
      montoCup: monto,
      dias: dias,
      motivo: motivo,
    );

void main() {
  group('puros G142 ficha', () {
    test('D15: edad y nacimiento con edad', () {
      final hoy = DateTime(2026, 12, 1);
      expect(ui_inv.edadDesdeFechaNac('2003-02-15', hoy), 23);
      expect(ui_inv.edadDesdeFechaNac('2003-12-25', hoy), 22);
      expect(ui_inv.edadDesdeFechaNac('basura', hoy), isNull);
      expect(ui_inv.edadDesdeFechaNac(null, hoy), isNull);
      expect(ui_inv.textoNacimientoConEdad('2003-02-15', hoy),
          '15/02/2003 · 23 años');
    });

    test('D14: URI de llamada solo con número local válido', () {
      expect(ui_inv.uriLlamadaInvitado('58112233'), 'tel:+5358112233');
      expect(ui_inv.uriLlamadaInvitado('5358112233'), 'tel:+5358112233');
      expect(ui_inv.uriLlamadaInvitado('123'), isNull);
      expect(ui_inv.uriLlamadaInvitado(''), isNull);
    });

    test('F18/X7/D7: el historial nombra actor, vencido y monto', () {
      final conf = ui_inv.textoHistorialPlusInvitado(
          _h('reporte_confirmado', '2026-11-20', actor: 'Jc', monto: 1000));
      expect(conf, contains('confirmado por Jc'));
      expect(conf, contains('1.000 CUP'));
      final rech = ui_inv.textoHistorialPlusInvitado(
          _h('reporte_rechazado', '2026-11-05', actor: 'Jc'));
      expect(rech, contains('rechazado por Jc'));
      final venc = ui_inv.textoHistorialPlusInvitado(
          _h('reporte_vencido', '2026-11-15', monto: 1000));
      expect(venc, contains('vencido sin decidir'));
      expect(venc, contains('1.000 CUP'));
      expect(venc, isNot(contains('Acción registrada')));
      final pend = ui_inv.textoHistorialPlusInvitado(
          _h('reporte_pendiente', '2026-11-30', monto: 1000));
      expect(pend, contains('1.000 CUP'));
    });

    test('D21: monto pagado = último reporte confirmado', () {
      expect(
          ui_inv.montoPagadoPlus([
            _h('reporte_confirmado', '2026-10-01', monto: 500),
            _h('reporte_confirmado', '2026-11-20', monto: 1000),
            _h('plus_cortesia', '2026-11-25', dias: 15),
          ]),
          1000);
      expect(ui_inv.montoPagadoPlus(const []), isNull);
    });

    test('B-05 (Yunque): sin fechas, el monto es el PRIMERO '
        'de la lista (el historial baja en orden descendente), '
        'no el último', () {
      PlusHistorialItem sinFecha(double monto) => PlusHistorialItem(
          tipo: 'reporte_confirmado', montoCup: monto);
      expect(
          ui_inv.montoPagadoPlus([sinFecha(1000), sinFecha(500)]),
          1000,
          reason: 'la lista viene de más nuevo a más viejo: '
              'el último de la lista es el pago más VIEJO');
      // Con fechas, la mayor manda aunque haya un pago sin
      // fecha delante.
      expect(
          ui_inv.montoPagadoPlus([
            sinFecha(999),
            _h('reporte_confirmado', '2026-11-20', monto: 1000),
          ]),
          1000);
    });

    test('D19/EF5: línea única ordenada y sin duplicados; sin visitas',
        () {
      final eventos = ui_inv.lineaTiempoInvitado(
        [
          _h('plus_cortesia', '2026-11-10', dias: 15, actor: 'Jc'),
          _h('reporte_confirmado', '2026-11-20', monto: 1000),
        ],
        [
          AccionStaffInvitado(
              accion: 'plus_cortesia',
              actor: 'Jc',
              fecha: DateTime.parse('2026-11-10')),
          AccionStaffInvitado(
              accion: 'vida_extender',
              actor: 'Jc',
              fecha: DateTime.parse('2026-11-25'),
              detalle: const {'dias': 30}),
        ],
      );
      expect(eventos.length, 3,
          reason: 'la cortesía duplicada (historial + staff) cuenta una vez');
      expect(eventos.first.tipo, 'vida_extender',
          reason: 'orden de más nuevo a más viejo');
      expect(eventos.map((e) => e.tipo),
          isNot(contains('visita')));
    });

    test('EF1: partirLote solo suma sobre activo con el permiso de la ficha',
        () {
      const inv = InvitadoResumen(
          id: 'i1',
          nombre: 'Uno',
          telefono: '58112233',
          estado: 'activo',
          plusActivo: true);
      final sinPermiso = ui_inv.partirLote([inv], 'plus_cortesia');
      expect(sinPermiso.aplicables, isEmpty);
      final conPermiso = ui_inv.partirLote([inv], 'plus_cortesia',
          permitirSumarCortesiaActivo: true);
      expect(conPermiso.aplicables.length, 1);
    });

    test('X6/ND1: la ventana residual es el fin del Plus + 90 días', () {
      expect(ui_inv.finVentanaResidualPlus(DateTime(2026, 12, 31)),
          DateTime(2027, 3, 31));
      expect(ui_inv.finVentanaResidualPlus(null), isNull);
    });

    test('B-04 (Yunque): con el Plus revocado NO hay ventana '
        'residual que prometer (F11 la cortó en el servidor)',
        () {
      expect(
          ui_inv.finVentanaResidualPlus(DateTime(2026, 12, 31),
              estado: 'revocado'),
          isNull);
      expect(
          ui_inv.finVentanaResidualPlus(DateTime(2026, 12, 31),
              estado: 'vencido'),
          DateTime(2027, 3, 31));
      expect(
          ui_inv.finVentanaResidualPlus(DateTime(2026, 12, 31),
              estado: 'activo'),
          DateTime(2027, 3, 31));
    });

    test('HD9→V3 §8.1: el umbral de por vencer de la ficha '
        'es 3, como en la lista', () {
      // La 1.43 afirmaba «7, igual que en las demás
      // pantallas» y era falso: la lista avisaba a 3. La
      // V3 unifica el aviso en 3 (el filtro sigue
      // explorando a 7).
      expect(ui_inv.kDiasPlusPorVencerFicha, 3);
    });

    test('D4: el id destacado se resuelve entre los pendientes del invitado',
        () {
      ReportePlus rep(String id, String inv, double monto, String fecha) =>
          ReportePlus(
            id: id,
            invitadoId: inv,
            nombre: 'Uno',
            telefono: '58112233',
            monto: monto,
            referencia: 'ref',
            banco: 'BANDEC',
            movilOrigen: '58112233',
            creadoEn: DateTime.parse(fecha),
          );
      final pendientes = [
        rep('7', 'otro', 1000, '2026-11-30T10:00:00'),
        rep('8', 'inv-1', 500, '2026-11-28T10:00:00'),
        rep('9', 'inv-1', 1000, '2026-11-30T10:01:00'),
      ];
      expect(
          ui_inv.idReportePendienteDestacado(
              invitadoId: 'inv-1',
              pendientes: pendientes,
              montoCup: 1000,
              fecha: DateTime.parse('2026-11-30T10:00:00')),
          '9',
          reason: 'con varios, gana igual monto y fecha cercana');
      expect(
          ui_inv.idReportePendienteDestacado(
              invitadoId: 'inv-1',
              pendientes: [pendientes[1]],
              montoCup: 1000),
          '8',
          reason: 'uno solo del invitado: ese');
      expect(
          ui_inv.idReportePendienteDestacado(
              invitadoId: 'nadie', pendientes: pendientes),
          isNull);
    });

    test('X2 servidor: REPORTES_PLUS_PENDIENTES se mapea a texto llano', () {
      final e = mapearErrorInvitado(
          Exception('P0001: REPORTES_PLUS_PENDIENTES'));
      expect(e.codigo, 'REPORTES_PLUS_PENDIENTES');
      expect(e.mensaje,
          'Tiene un reporte Plus sin decidir: decídelo antes de convertirlo.');
    });
  });

  // -----------------------------------------------------------------
  // Widget
  // -----------------------------------------------------------------
  group('widget G142 ficha', () {
    Future<void> bdVacia() async {
      final dir = await getDatabasesPath();
      for (final sufijo in ['', '-wal', '-shm']) {
        try {
          await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
        } catch (_) {}
      }
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    }

    Future<void> drenar(WidgetTester tester,
        {int vueltas = 12, int ms = 110}) async {
      for (var i = 0; i < vueltas; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration(milliseconds: ms));
        });
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    String jwtDeMentira(String email) {
      String b64(Map<String, dynamic> m) => base64Url
          .encode(utf8.encode(jsonEncode(m)))
          .replaceAll('=', '');
      final header = b64({'alg': 'HS256', 'typ': 'JWT'});
      final payload = b64({
        'sub': '00000000-0000-0000-0000-0000000000aa',
        'aud': 'authenticated',
        'exp': 4102444800,
        'iat': 1700000000,
        'email': email,
        'role': 'authenticated',
      });
      return '$header.$payload.firma-de-mentira';
    }

    Future<void> fijarSesion(WidgetTester tester, String email) async {
      final sesion = jsonEncode({
        'access_token': jwtDeMentira(email),
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'refresh-de-mentira',
        'user': {
          'id': '00000000-0000-0000-0000-0000000000aa',
          'aud': 'authenticated',
          'email': email,
          'app_metadata': {'provider': 'email'},
          'user_metadata': <String, dynamic>{},
          'created_at': '2024-01-01T00:00:00.000Z',
        },
      });
      await tester.runAsync(() async {
        await Supabase.instance.client.auth.setInitialSession(sesion);
      });
    }

    Map<String, dynamic> detalleJson() => {
          'invitado': {
            'id': 'inv-1',
            'nombre': 'Invitado Uno',
            'telefono': '58112233',
            'fecha_nac': '2003-02-15',
            'estado': 'activo',
            'creado_en': '2026-11-01T10:00:00',
            'caduca_en': '2027-03-31T16:59:00',
          },
          'plus': {
            'estado': 'activo',
            'activo': true,
            'hasta': '2026-12-31T10:00:00',
            'dias_restantes': 20,
            'origen': 'pago',
            'historial': [
              {
                'tipo': 'reporte_pendiente',
                'fecha': '2026-11-30T10:00:00',
                'monto_cup': 1000,
              },
              {
                'tipo': 'reporte_confirmado',
                'fecha': '2026-11-20T10:00:00',
                'monto_cup': 1000,
                'actor': 'Jc',
                'hasta': '2026-12-31T10:00:00',
              },
              {
                'tipo': 'reporte_vencido',
                'fecha': '2026-11-15T10:00:00',
                'monto_cup': 1000,
              },
              {
                'tipo': 'plus_cortesia',
                'fecha': '2026-11-10T10:00:00',
                'dias': 15,
                'actor': 'Jc',
              },
              {
                'tipo': 'reporte_rechazado',
                'fecha': '2026-11-05T10:00:00',
                'actor': 'Jc',
                'motivo': 'sin referencia',
              },
            ],
          },
          'staff_acciones': [
            {
              'accion': 'plus_cortesia',
              'actor': 'Jc',
              'fecha': '2026-11-10T10:00:00',
              'detalle': {'dias': 15},
            },
            {
              'accion': 'vida_extender',
              'actor': 'Jc',
              'fecha': '2026-11-25T10:00:00',
              'detalle': {'dias': 30},
            },
          ],
        };

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
          url: 'http://127.0.0.1:9', publishableKey: 'dummy');
      final docs = await Directory.systemTemp.createTemp('g142_docs');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async => docs.path);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
              const EventChannel('com.llfbandit.app_links/events'),
              MockStreamHandler.inline(onListen: (_, __) {}));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('com.llfbandit.app_links/messages'),
              (call) async => null);
    });

    setUp(() async {
      await bdVacia();
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = () async => 0;
    });

    tearDown(() {
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = null;
    });

    testWidgets('ficha G142 completa sobre Plus activo de pago',
        (tester) async {
      await fijarSesion(tester, 'jctr0602@ironbody.gym');
      ui_inv.servicioInvitadosParaTest = InvitadosService(
        rpc: (nombre, params) async {
          if (nombre == 'invitado_detalle') return detalleJson();
          return <String, dynamic>{};
        },
      );
      await tester.pumpWidget(const MaterialApp(
          home: ui_inv.InvitadoDetalleScreen(invitadoId: 'inv-1')));
      await drenar(tester);

      // F9 + D17 + EF4 + D15 en la tarjeta de datos.
      expect(find.textContaining('Teléfono no verificado'), findsNothing);
      expect(find.text('Estado'), findsNothing);
      expect(find.textContaining('23 años'), findsWidgets);
      expect(find.textContaining('16:59'), findsNothing,
          reason: 'EF4: Caduca sin hora');
      // D14: WhatsApp una sola vez y en la fila del teléfono;
      // fuera el botón duplicado de Acciones.
      expect(find.text('Escribir por WhatsApp'), findsNothing);
      expect(find.widgetWithText(TextButton, 'WhatsApp'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Llamar'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Copiar'), findsOneWidget);

      // D20 + D13 + EF1/HD3 en la tarjeta Plus (va ANTES de
      // la de sync en la ficha: el recorrido del test baja
      // en orden, sin volver arriba).
      await tester.scrollUntilVisible(
          find.text('Sumar cortesía'), 300,
          scrollable: find.byType(Scrollable).first);
      await drenar(tester, vueltas: 4);
      expect(find.text('Origen: pago'), findsWidgets);
      expect(find.text('Editar precio del Plus (en Precios)'),
          findsNothing);
      expect(find.text('Precio del Plus:'), findsNothing,
          reason: 'D13: con Plus activo el precio no va como dato');
      expect(find.widgetWithText(FilledButton, 'Sumar cortesía'),
          findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Quitar Plus'),
          findsOneWidget);
      expect(find.textContaining('se confirmaron'), findsNothing,
          reason: 'D21: junto al botón no va texto de dinero');

      // EF2/D18: sync en cero plegado a una línea.
      // 1.44 (V3 · tabla de jerga filas 40-43): la tarjeta
      // se llama «Sus medidas y datos» y el vacío dice
      // «Aún no ha sincronizado medidas.».
      await tester.scrollUntilVisible(
          find.textContaining('Aún no ha sincronizado medidas'),
          300,
          scrollable: find.byType(Scrollable).first);
      await drenar(tester, vueltas: 4);
      expect(find.textContaining('Aún no ha sincronizado medidas'),
          findsWidgets);
      expect(find.textContaining('Medidas autodeclaradas'), findsNothing);

      // D19/HD10/F8 → V3 §7.1: la línea de tiempo va SIN el
      // reporte pendiente (bloque propio en segunda
      // posición, verificado en el segmento D7 de abajo):
      // quedan 5 eventos, plegados a 3.
      await tester.scrollUntilVisible(
          find.text('Ver historial completo (5)'), 300,
          scrollable: find.byType(Scrollable).first);
      await drenar(tester, vueltas: 4);
      expect(find.textContaining('vencido sin decidir'), findsWidgets,
          reason: 'sin el reporte, el vencido es el 3º y '
              'entra en el plegado');
      expect(find.textContaining('rechazado por Jc'), findsNothing,
          reason: 'plegado: el rechazado es el 5º y no se pinta aún');
      await tester.tap(find.text('Ver historial completo (5)'));
      await drenar(tester, vueltas: 4);
      expect(find.textContaining('vencido sin decidir'), findsWidgets);
      expect(find.textContaining('rechazado por Jc'), findsWidgets);
      // EF5: la cortesía no se cuenta dos veces.
      expect(find.textContaining('Cortesía de 15 días'),
          findsOneWidget);

      // D7·F8 + D4: tocar la fila del reporte pendiente abre
      // la bandeja (con el destacado resuelto si se puede;
      // en el test el servicio real no responde y abre sin
      // destacado, que es el degradado previsto). La fila se
      // trae a la vista y se da tiempo a que la resolución
      // del id falle contra el servidor de mentira.
      await tester.scrollUntilVisible(
          find.textContaining('Reporte de pago pendiente'), -300,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(
          find.textContaining('Reporte de pago pendiente'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Reporte de pago pendiente'));
      await drenar(tester, vueltas: 30);
      expect(find.byType(ui_rep.ReportesPlusScreen), findsOneWidget);
      await tester.pageBack();
      await drenar(tester, vueltas: 6);

      // EF1: «Sumar cortesía» abre su diálogo con el aviso.
      // 1.44 (V3 §7.1): la tarjeta Plus va quinta (tras
      // Visitas) y la línea de tiempo séptima: desde el
      // final se vuelve arriba del todo por la posición y
      // se baja hasta la tarjeta (el scrollUntilVisible
      // subiendo no la encontraba en el nuevo orden).
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.scrollUntilVisible(
          find.text('Sumar cortesía'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(
          find.widgetWithText(FilledButton, 'Sumar cortesía'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(FilledButton, 'Sumar cortesía'));
      await drenar(tester, vueltas: 6);
      expect(find.text('Sumar cortesía'), findsWidgets);
      expect(find.textContaining('sin cobro en caja'), findsWidgets);
      expect(find.textContaining('sin pisar lo pagado'), findsWidgets);
      await tester.tap(find.text('Cancelar'));
      await drenar(tester, vueltas: 4);

      // D21: el diálogo de Quitar un Plus de pago avisa el monto.
      await tester.scrollUntilVisible(find.text('Quitar Plus'), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(
          find.widgetWithText(OutlinedButton, 'Quitar Plus'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(OutlinedButton, 'Quitar Plus'));
      await drenar(tester, vueltas: 6);
      expect(find.textContaining('se confirmaron'), findsWidgets);
      expect(find.textContaining('1.000 CUP'), findsWidgets);
      await tester.tap(find.text('Cancelar'));
      await drenar(tester, vueltas: 4);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
    });

    // Panel Neon 1.42 (P3-H7): el diálogo REAL de la
    // cortesía (el mismo _DialogoLote de la lista, abierto
    // desde la ficha): días personalizados en el campo de
    // verdad y el motivo OBLIGATORIO bloqueando Confirmar
    // aunque los días sean válidos — la suite solo cazaba
    // las funciones puras.
    testWidgets('P3-H7: «Sumar cortesía» en el diálogo '
        'real — días 1–365 y motivo obligatorio en vivo',
        (tester) async {
      await fijarSesion(tester, 'jctr0602@ironbody.gym');
      Map<String, dynamic>? paramsLote;
      ui_inv.servicioInvitadosParaTest = InvitadosService(
        rpc: (nombre, params) async {
          if (nombre == 'invitado_detalle') return detalleJson();
          if (nombre == 'invitado_accion_lote') {
            paramsLote = params;
            return {
              'ok': true,
              'accion': 'plus_cortesia',
              'aplicados': 1,
              'omitidos': 0,
              'fallidos': 0,
              'items': [
                {
                  'id': 'inv-1',
                  'ok': true,
                  'codigo': 'aplicada',
                  'plus_hasta': '2027-03-31T00:00:00Z',
                },
              ],
            };
          }
          return <String, dynamic>{};
        },
      );
      await tester.pumpWidget(const MaterialApp(
          home: ui_inv.InvitadoDetalleScreen(invitadoId: 'inv-1')));
      await drenar(tester);
      await tester.scrollUntilVisible(
          find.text('Sumar cortesía'), 300,
          scrollable: find.byType(Scrollable).first);
      await drenar(tester, vueltas: 4);
      await tester.ensureVisible(
          find.widgetWithText(FilledButton, 'Sumar cortesía'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.widgetWithText(FilledButton, 'Sumar cortesía'));
      await drenar(tester, vueltas: 6);

      final dialogo = find.byType(AlertDialog);
      expect(dialogo, findsOneWidget);
      Finder botonConfirmar() => find.descendant(
          of: dialogo,
          matching: find.widgetWithText(FilledButton, 'Confirmar'));
      Finder campoDias() => find.descendant(
          of: dialogo, matching: find.byType(TextField)).first;

      // El campo de días personalizados EXISTE en el
      // diálogo real de la cortesía (no solo en la función
      // pura).
      expect(
          find.descendant(
              of: dialogo,
              matching:
                  find.text('Otros días (1–365)')),
          findsOneWidget);
      // Sin motivo, Confirmar nace bloqueado.
      expect(tester.widget<FilledButton>(botonConfirmar()).onPressed,
          isNull,
          reason: 'motivo obligatorio: sin él no se confirma');

      // Días fuera de rango o no numéricos: error en el
      // campo y bloqueo.
      for (final malo in ['0', '366', 'abc']) {
        await tester.enterText(campoDias(), malo);
        await tester.pump();
        expect(
            tester.widget<FilledButton>(botonConfirmar()).onPressed,
            isNull,
            reason: '«$malo» no es un día válido 1–365');
      }
      expect(
          find.descendant(
              of: dialogo, matching: find.text('Entre 1 y 365 días')),
          findsOneWidget);

      // Días VÁLIDOS (90) sin motivo: Confirmar SIGUE
      // bloqueado — el motivo manda aunque el resto esté
      // bien (el hueco exacto que señaló el panel).
      await tester.enterText(campoDias(), '90');
      await tester.pump();
      expect(
          find.descendant(
              of: dialogo, matching: find.text('Días efectivos: 90')),
          findsOneWidget);
      expect(tester.widget<FilledButton>(botonConfirmar()).onPressed,
          isNull,
          reason: 'con días válidos pero sin motivo, '
              'Confirmar no se habilita');

      // Con motivo (chip), Confirmar vive y la RPC viaja
      // con p_dias=90 y el motivo.
      await tester.tap(find.descendant(
          of: dialogo, matching: find.text('Cortesía')));
      await tester.pump();
      expect(tester.widget<FilledButton>(botonConfirmar()).onPressed,
          isNotNull);
      await tester.tap(botonConfirmar());
      await drenar(tester, vueltas: 8);
      expect(paramsLote, isNotNull,
          reason: 'la acción de lote llegó a la RPC');
      expect(paramsLote?['p_accion'], 'plus_cortesia');
      expect(paramsLote?['p_dias'], 90,
          reason: 'el personalizado del diálogo manda '
              'sobre el preset');
      expect(paramsLote?['p_motivo'], contains('Cortesía'));
      expect(tester.takeException(), isNull);
    });

    // Panel Neon 1.42 (P3-H7): el texto de la conversión
    // dice la verdad del residual (H07) — ninguna aserción
    // del repo lo cazaba: +90 días, Plan y Progreso, sin
    // «pausa» ni «revive».
    testWidgets('P3-H7: la tarjeta «Convertir en cliente» '
        'dice el residual: Plan y Progreso hasta 90 días '
        'después del fin del Plus', (tester) async {
      await fijarSesion(tester, 'jctr0602@ironbody.gym');
      ui_inv.servicioInvitadosParaTest = InvitadosService(
        rpc: (nombre, params) async {
          if (nombre == 'invitado_detalle') return detalleJson();
          return <String, dynamic>{};
        },
      );
      await tester.pumpWidget(const MaterialApp(
          home: ui_inv.InvitadoDetalleScreen(invitadoId: 'inv-1')));
      await drenar(tester);
      await tester.scrollUntilVisible(
          find.textContaining('Si tiene Plus, al convertirse'),
          300,
          scrollable: find.byType(Scrollable).first);
      await drenar(tester, vueltas: 4);
      final texto = tester.widget<Text>(
          find.textContaining('Si tiene Plus, al convertirse'));
      expect(texto.data, contains('hasta 90 días después del fin'),
          reason: 'la ventana residual es el fin del Plus '
              '+ 90 días, fijo (X6/H07)');
      expect(texto.data, contains('su Plan y su Progreso'),
          reason: 'lo que sigue abierto es Plan y Progreso');
      expect(texto.data, isNot(contains('pausa')),
          reason: 'el residual no «pausa»: sigue abierto');
      expect(texto.data, isNot(contains('revive')),
          reason: 'ni «revive»: nunca se cerró');
      expect(tester.takeException(), isNull);
    });
  });
}
