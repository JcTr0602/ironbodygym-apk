/// INV-LISTA-G142 (Gestión 1.42): señales y diseño de la LISTA
/// de invitados.
///
/// Piezas (fuentes citadas en el Paso 0 del carril):
/// - F6: si el conteo de reportes falla por red, la lista lo
///   dice con su reintento (LISTADO_CONSOLIDADO, «Señales»).
/// - X8: al volver de la bandeja, contador e insignias se
///   recargan (la vía es _cargar tras el pop; aquí se prueba
///   que el chip usa la ruta con retorno).
/// - F7: cada invitado con reporte por confirmar se marca en
///   su fila.
/// - F19 ampliado: «este teléfono también es de un cliente»
///   visible en la fila de la lista.
/// - F13: filtro local de candidatos a hacerse clientes.
/// - F14: pista visible de la selección múltiple.
/// - F15: «cargar más» con el mismo denominador que muestra.
/// - F16 + X9: sin conexión, búsqueda/orden/filtros vivos
///   sobre los datos guardados.
/// - D5: máx. 2 insignias por fila y plantilla única de
///   metadatos Plus («Plus hasta el 31/12/2026 · origen:
///   pago»); ND6: chips de filtro en cero no se pintan;
///   D9·ND3: tres vacíos distintos.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:ironbody_gym/ui/reportes_plus.dart' as ui_rep;
import 'package:ironbody_gym/visitas_invitados.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ---------------------------------------------------------------------------
// Puros
// ---------------------------------------------------------------------------

InvitadoResumen _inv(String id, String nombre,
        {String estado = 'activo', int dias = 24}) =>
    InvitadoResumen(
      id: id,
      nombre: nombre,
      telefono: '58112233',
      estado: estado,
      diasRestantes: dias,
    );

void _puros() {
  group('D5 plan de insignias', () {
    test('máximo 2 insignias y el resto a metadatos en orden fijo', () {
      final plan = planInsigniasFilaInvitado(
        estado: '⭐ PLUS',
        reportePendiente: true,
        autoConvertido: false,
        candidato: true,
        telefonoYaCliente: true,
        visitas: 9,
      );
      expect(plan.insignias.length, 2);
      expect(plan.insignias.first.clave, 'reporte');
      expect(plan.insignias[1].clave, 'estado');
      expect(
          plan.metadatos,
          containsAllInOrder([
            '⭐ Listo para inscribirse',
            '📱 También es cliente',
            '👣 9 visitas en 30 días',
          ]));
    });

    test('sin señales, plan vacío', () {
      final plan = planInsigniasFilaInvitado();
      expect(plan.insignias, isEmpty);
      expect(plan.metadatos, isEmpty);
    });

    test('plantilla Plus única (D5)', () {
      expect(lineaPlusInvitado(fechaHasta: '31/12/2026', origen: 'pago'),
          'Plus hasta el 31/12/2026 · origen: pago');
      expect(lineaPlusInvitado(fechaHasta: '31/12/2026', origen: 'cortesia'),
          'Plus hasta el 31/12/2026 · origen: cortesía');
      expect(lineaPlusInvitado(fechaHasta: '31/12/2026', origen: null),
          'Plus hasta el 31/12/2026');
    });
  });

  group('F13 candidatos / F7 con reporte (filtros locales puros)', () {
    test('candidato = visitas al umbral, ni convertido ni en conversión', () {
      final lista = [
        _inv('a', 'Ana'),
        _inv('b', 'Beto', estado: 'convertido'),
        _inv('c', 'Cora', estado: 'en_conversion'),
        _inv('d', 'Dario'),
      ];
      final out = filtrarInvitadosCandidatos(lista,
          visitasPorId: {'a': 8, 'b': 9, 'c': 9, 'd': 3}, umbral: 8);
      expect(out.map((i) => i.id), ['a']);
    });

    test('con reporte filtra por ids de pendientes', () {
      final lista = [_inv('a', 'Ana'), _inv('b', 'Beto')];
      final out = filtrarInvitadosConReporte(lista, idsConReporte: {'b'});
      expect(out.map((i) => i.id), ['b']);
    });
  });
}

// ---------------------------------------------------------------------------
// Widgets (harness de la sonda 1.39: servidor HTTP falso + Supabase)
// ---------------------------------------------------------------------------

Future<void> _bdVacia() async {
  final dir = await getDatabasesPath();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('${p.join(dir, 'ironbody.db')}$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 10, int ms = 60}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Asentado de cierre (P3-H8): agota los temporizadores
/// que la bandeja/AppLog dejan programados (volcado de
/// logs a los 10 s) para el invariante de fin de test.
Future<void> _asentar(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump(const Duration(seconds: 4));
  }
}

String _jwtFalso(String email, String sub) {
  String b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
  return '${b64('{"alg":"HS256","typ":"JWT"}')}'
      '.${b64('{"exp":$exp,"sub":"$sub",'
          '"email":"$email","aud":"authenticated"}')}'
      '.firma';
}

class _HttpReal extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    HttpOverrides.global = null;
    try {
      return HttpClient(context: context);
    } finally {
      HttpOverrides.global = this;
    }
  }
}

Future<HttpServer> _servidorFake() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'POST' && path.endsWith('/auth/v1/token')) {
        final cuerpo = await utf8.decoder.bind(req).join();
        final datos = jsonDecode(cuerpo) as Map<String, dynamic>;
        final email = '${datos['email'] ?? ''}';
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'access_token': _jwtFalso(email, 'uuid-dueno'),
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh-falso',
          'user': {
            'id': 'uuid-dueno',
            'email': email,
            'aud': 'authenticated',
            'app_metadata': {'telegram_id': 735772141},
            'user_metadata': {},
          },
        }));
      } else if (req.method == 'GET') {
        res.headers.contentType = ContentType.json;
        res.write('[]');
      } else {
        res.statusCode = 201;
        res.write('[]');
      }
    } finally {
      await res.close();
    }
  });
  return server;
}

Map<String, dynamic> _invJson(String id, String nombre,
        {bool plus = false, bool telCliente = false}) =>
    {
      'id': id,
      'nombre': nombre,
      'telefono': '58112233',
      'estado': 'activo',
      'creado_en': '2026-11-20T10:00:00',
      'caduca_en': '2026-12-15T10:00:00',
      'dias_restantes': 24,
      if (plus) ...{
        'plus_activo': true,
        'plus_hasta': '2026-12-31T10:00:00',
        'plus_dias_restantes': 30,
        'plus_origen': 'pago',
      },
      if (telCliente) 'telefono_ya_cliente': true,
    };

InvitadosService _svc({
  List<Map<String, dynamic>>? filas,
  int total = 2,
  bool vacio = false,
  bool falla = false,
}) =>
    InvitadosService(
      rpc: (nombre, params) async {
        if (falla) throw Exception('red caída (fake)');
        if (nombre == 'invitados_listar') {
          final filtro = '${params?['p_filtro'] ?? 'todos'}';
          if (vacio) return {'invitados': <dynamic>[]};
          if (filtro != 'todos') return {'invitados': <dynamic>[]};
          return {'invitados': filas ?? _dos()};
        }
        if (nombre == 'invitados_resumen') {
          return {
            'total': vacio ? 0 : total,
            'solicitudes': 0,
            'nuevos': 1,
            'por_expirar': 0,
            'plus': 1,
            'plus_por_vencer': 0,
            'caducados': 0,
            'convertidos': 0,
          };
        }
        return null;
      },
    );

List<Map<String, dynamic>> _dos() => [
      _invJson('a', 'Ana Torres', plus: true, telCliente: true),
      _invJson('b', 'Beto Ruiz'),
    ];

ReportePlus _reporte(String invitadoId) => ReportePlus(
      id: '7',
      invitadoId: invitadoId,
      nombre: 'Ana Torres',
      telefono: '58112233',
      monto: 1000,
      referencia: 'REF1',
      banco: 'BANDEC',
      movilOrigen: '58112233',
      creadoEn: DateTime(2026, 12, 1, 9),
    );

void main() {
  _puros();

  late HttpServer server;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    HttpOverrides.global = _HttpReal();
    server = await _servidorFake();
    await Supabase.initialize(
      url: 'http://${server.address.host}:${server.port}',
      anonKey: 'anon-falsa',
    );
    final docs = await Directory.systemTemp.createTemp('invlista142_docs');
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

  tearDownAll(() async {
    await server.close(force: true);
  });

  setUp(() async {
    await _bdVacia();
    ui_inv.servicioInvitadosParaTest = _svc();
    ui_inv.conteoReportesPlusParaTest = () async => 0;
    ui_inv.reportesPendientesParaTest = null;
  });

  tearDown(() {
    ui_inv.servicioInvitadosParaTest = null;
    ui_inv.conteoReportesPlusParaTest = null;
    ui_inv.reportesPendientesParaTest = null;
  });

  Future<void> montar(WidgetTester tester,
      {String filtroInicial = 'todos'}) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.oscuro(),
      home: Scaffold(
          // UniqueKey por montaje: sin ella, un segundo montar
          // en el mismo test reutiliza el State y no recarga.
          body: ui_inv.InvitadosScreen(
              key: UniqueKey(), embebido: true, filtroInicial: filtroInicial)),
    ));
    await _drenar(tester);
    await tester.pump(const Duration(milliseconds: 450));
  }

  testWidgets(
      'F7+F19+D5→V3 §4: la tarjeta marca reporte (principal), '
      'el aviso de teléfono en su línea ámbar y la plantilla '
      'Plus', (tester) async {
    ui_inv.reportesPendientesParaTest = () async => [_reporte('a')];
    ui_inv.conteoReportesPlusParaTest = null;
    await montar(tester);
    expect(find.text('⭐ Reporte por confirmar'), findsOneWidget);
    // V3: el Plus sin urgencia NO es insignia de estado: lo
    // dice su línea, con la plantilla única de D5.
    expect(find.text('⭐ PLUS'), findsNothing);
    expect(
        find.text('⭐ Plus hasta el 31/12/2026 · origen: pago'), findsOneWidget);
    // F19 → §4.3: línea ámbar propia, no insignia.
    expect(find.text('⚠ Este número ya es de un cliente'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'F6: si el conteo de reportes falla, la lista lo dice '
      'y el reintento lo recupera', (tester) async {
    var intentos = 0;
    ui_inv.conteoReportesPlusParaTest = () async {
      intentos++;
      if (intentos == 1) throw Exception('red (fake)');
      return 2;
    };
    await montar(tester);
    expect(
        find.text('Reportes Plus: sin verificar · Reintentar'), findsOneWidget);
    // El chip vive en la fila horizontal de filtros: a 360 dp
    // puede nacer fuera del borde y hay que traerlo a la vista
    // antes de tocarlo.
    await tester
        .ensureVisible(find.text('Reportes Plus: sin verificar · Reintentar'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Reportes Plus: sin verificar · Reintentar'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Reportes Plus por atender (2)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ND6→V3 §2: la hoja muestra los filtros del servidor '
      'con su conteo (también en cero) y oculta los locales '
      'en cero; la ayuda trae «Seleccionar»', (tester) async {
    await montar(tester);
    // La ayuda de la V3: frase corta + botón de texto.
    expect(find.text('Toca una tarjeta para ver su ficha.'),
        findsOneWidget);
    expect(find.text('Seleccionar'), findsOneWidget);
    await tester.tap(find.text('Todos (2)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Filtrar invitados'), findsOneWidget);
    // Del servidor: TODOS con su número, también los de
    // cero (A-02: el servidor manda).
    expect(find.text('Nuevos (1)'), findsOneWidget);
    expect(find.text('Plus (1)'), findsOneWidget);
    expect(find.text('Cuenta por vencer (0)'), findsOneWidget);
    expect(find.text('Vencidos (0)'), findsOneWidget);
    // Locales en cero fiable: no se pintan (N-13).
    expect(find.textContaining('Listos para inscribir'),
        findsNothing);
    expect(find.textContaining('Con pago por revisar'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('F13: el chip de candidatos filtra sobre lo cargado',
      (tester) async {
    // Visitas locales de Ana por encima del umbral → candidata
    // (mismo sembrado que la Jornada 2: umbral fijado a 2).
    await fijarUmbralVisitasInvitado(2);
    final ahora = DateTime.now().toIso8601String();
    for (var i = 0; i < 2; i++) {
      await LocalDb.instance.registrarVisitaInvitado(
        clave: 'tel:58112233',
        invitadoId: 'a',
        nombre: 'Ana Torres',
        tsIso: ahora,
      );
    }
    await montar(tester);
    // V3: el filtro local vive en la hoja, grupo «Tipo».
    await tester.tap(find.text('Todos (2)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Listos para inscribir (1)'), findsOneWidget);
    // La hoja es desplazable: se sube su cuerpo hasta
    // que la fila del grupo «Tipo» sea tocable.
    await tester.drag(
        find.byType(SingleChildScrollView).last, const Offset(0, -240));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Listos para inscribir (1)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Ana Torres'), findsOneWidget);
    expect(find.text('Beto Ruiz'), findsNothing);
    // El botón de filtros nombra el filtro local activo.
    expect(find.text('Por inscribir (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'F15→V3 §3.4: con búsqueda, la línea de conteo separa '
      'denominadores y el pie es «Ver más invitados»',
      (tester) async {
    ui_inv.servicioInvitadosParaTest = _svc(
      total: 120,
      filas: [
        _invJson('a', 'Ana Torres'),
        _invJson('b', 'Beto Ruiz'),
        _invJson('g', 'Gloria Paz'),
        _invJson('j', 'Jorge Díaz'),
        _invJson('l', 'Laura Mena'),
        _invJson('pe', 'Pedro Sosa'),
        _invJson('r', 'Rosa Lima'),
      ],
    );
    await montar(tester);
    await tester.enterText(find.byType(TextField).first, 'Ana');
    // 2 vueltas (< 375 ms): la foto se toma ANTES de que
    // la auto-carga de la búsqueda (§3.1) traiga la
    // siguiente página sola.
    await _drenar(tester, vueltas: 2);
    // La línea de conteo (A-05): visibles contra lo
    // BAJADO, no contra el total del servidor.
    expect(
        find.text('1 de los 7 invitados que ya bajaron '
            'coinciden con «Ana»'),
        findsOneWidget);
    expect(find.text('Ver más invitados'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D9: tres vacíos distintos', (tester) async {
    // 1) Sin invitados: qué es un invitado, en una frase.
    ui_inv.servicioInvitadosParaTest = _svc(vacio: true);
    await montar(tester);
    expect(find.text('Todavía no hay invitados'), findsOneWidget);
    expect(find.textContaining('Un invitado es quien se registra'),
        findsOneWidget);

    // 2) Búsqueda sin resultados: «Sin resultados para "X"».
    ui_inv.servicioInvitadosParaTest = _svc();
    await montar(tester);
    await tester.enterText(find.byType(TextField).first, 'Xyz');
    await _drenar(tester, vueltas: 4);
    expect(find.text('Sin resultados para "Xyz"'), findsOneWidget);
    await tester.ensureVisible(find.text('Limpiar búsqueda'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Limpiar búsqueda'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Ana Torres'), findsOneWidget);

    // 3) Filtro en cero.
    await montar(tester, filtroInicial: 'plus');
    expect(find.text('Sin invitados en este filtro'), findsOneWidget);
    expect(find.text('Ver todos'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'F16+X9: sin conexión, búsqueda y filtros viven sobre '
      'la caché guardada', (tester) async {
    // Primera visita con red: pinta y guarda la caché «Todos».
    await montar(tester);
    expect(find.text('Ana Torres'), findsOneWidget);
    // Segunda visita sin red: la caché manda y las
    // herramientas locales siguen visibles y vivas.
    ui_inv.servicioInvitadosParaTest = _svc(falla: true);
    await montar(tester);
    // La banda offline (el snack del refresco fallido también
    // dice «sin conexión»: se busca el texto propio de la banda).
    expect(find.textContaining('solo consulta (puedes inscribirlo)'),
        findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    // V3: sin chips — la fila dual vive también sin
    // conexión, sobre la copia guardada.
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('Todos (2)'), findsOneWidget);
    expect(find.text('Sugerido'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Ana');
    await _drenar(tester, vueltas: 4);
    expect(find.text('Ana Torres'), findsOneWidget);
    expect(find.text('Beto Ruiz'), findsNothing);
    // La búsqueda sigue VISIBLE (nadie atrapado en un filtro
    // invisible, X9): limpiarla devuelve la lista guardada.
    await tester.tap(find.byTooltip('Limpiar búsqueda'));
    await _drenar(tester, vueltas: 4);
    await tester.drag(
        find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Beto Ruiz'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Panel Neon 1.42 (P3-H8): X8 de verdad — se toca el
  // chip, se entra a la bandeja, se vuelve, y contador e
  // insignias llegan RELEÍDOS (la cabecera del archivo lo
  // declaraba sin que ningún test navegara).
  testWidgets(
      'X8: al volver de la bandeja, el contador y las '
      'insignias se recargan sin refresco manual',
      (tester) async {
    var lecturas = 0;
    var pendientes = [_reporte('a')];
    ui_inv.reportesPendientesParaTest = () async {
      lecturas++;
      return pendientes;
    };
    await montar(tester);
    expect(find.text('Reportes Plus por atender (1)'), findsOneWidget);
    expect(find.text('⭐ Reporte por confirmar'), findsOneWidget);
    final lecturasAntes = lecturas;
    // El chip puede nacer fuera del borde a 360 dp.
    await tester
        .ensureVisible(find.text('Reportes Plus por atender (1)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Reportes Plus por atender (1)'));
    await _drenar(tester, vueltas: 8);
    expect(find.byType(ui_rep.ReportesPlusScreen), findsOneWidget,
        reason: 'el chip abre la bandeja de reportes');
    // Mientras tanto, el reporte se decidió en otro
    // teléfono: la fuente ya no lo trae pendiente.
    pendientes = const [];
    await tester.pageBack();
    await _drenar(tester, vueltas: 8);
    expect(lecturas, greaterThan(lecturasAntes),
        reason: 'al volver, la lista RELEYÓ los pendientes '
            '(la vía _cargar tras el pop)');
    expect(find.text('Reportes Plus por atender (1)'), findsNothing,
        reason: 'el contador volvió actualizado: ya no hay '
            'reportes por atender');
    expect(find.text('⭐ Reporte por confirmar'), findsNothing,
        reason: 'la insignia de la fila también se recargó');
    expect(find.text('Ana Torres'), findsOneWidget,
        reason: 'la lista sigue viva tras el viaje');
    expect(tester.takeException(), isNull);
    await _asentar(tester);
  });

  // Panel Neon 1.42 (P3-H8): F16 con los chips PULSADOS
  // en su escenario de diseño — la conexión cae CON LA
  // PANTALLA ABIERTA (los pendientes ya se leyeron en la
  // sesión): al refrescar, el primer frame pinta la caché
  // conservando los ids, el chip local filtra sobre lo
  // guardado y el del servidor avisa en vez de fingir.
  // (En frío total — app abierta ya sin red — los ids de
  // reportes no viven en la caché G1, que guarda solo
  // resumen+lista: el chip local no puede pintarse; queda
  // anotado en el result.json del carril.)
  testWidgets(
      'F16 (P3-H8)→V3: cae la conexión con la lista abierta — '
      'el filtro local de la hoja filtra la caché y el del '
      'servidor avisa', (tester) async {
    ui_inv.reportesPendientesParaTest = () async => [_reporte('a')];
    await montar(tester);
    // Con red, la hoja trae el filtro local con su conteo.
    await tester.tap(find.text('Todos (2)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Con pago por revisar (1)'), findsOneWidget,
        reason: 'con red, la opción local nace de los '
            'pendientes leídos');
    await tester.ensureVisible(find.text('Con pago por revisar (1)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Con pago por revisar (1)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Beto Ruiz'), findsNothing,
        reason: 'el filtro local ya corre con red');
    // Se suelta desde la hoja (la activa se toca de nuevo).
    await tester.tap(find.text('Pago por revisar (1)'));
    await _drenar(tester, vueltas: 4);
    await tester.ensureVisible(find.text('Con pago por revisar (1)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Con pago por revisar (1)'));
    await _drenar(tester, vueltas: 4);
    await tester.drag(
        find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Beto Ruiz'), findsOneWidget);
    // Cae la conexión y el dueño refresca a mano.
    ui_inv.servicioInvitadosParaTest = _svc(falla: true);
    // Primero de vuelta arriba del todo y luego el tirón
    // del refresco: un fling solo, con la lista corrida,
    // no siempre engancha el RefreshIndicator.
    await tester.drag(
        find.byType(ListView).first, const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(
        find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await _drenar(tester, vueltas: 10);
    expect(find.textContaining('solo consulta (puedes inscribirlo)'),
        findsOneWidget,
        reason: 'la vista quedó en modo sin conexión '
            'sobre la caché');
    // La opción local sigue en la hoja (los ids leídos en
    // la sesión sobreviven al refresco sin red) y filtra
    // sobre lo guardado.
    await tester.tap(find.text('Todos (2)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Con pago por revisar (1)'), findsOneWidget,
        reason: 'la opción local sigue tras caer la red');
    await tester.ensureVisible(find.text('Con pago por revisar (1)'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Con pago por revisar (1)'));
    await _drenar(tester, vueltas: 4);
    expect(find.text('Ana Torres'), findsOneWidget,
        reason: 'la que tiene reporte sigue');
    expect(find.text('Beto Ruiz'), findsNothing,
        reason: 'el filtro local corrió sobre la caché, '
            'sin red');
    // Se suelta el filtro desde la misma hoja, por su pie
    // «Ver todos los invitados» (la vía del toque sobre la
    // opción activa ya quedó probada en línea, en el
    // segmento anterior; sin conexión, el toque sobre la
    // fila no aterrizaba en el arnés y la hoja quedaba
    // abierta — comprobado con volcado del árbol).
    await tester.tap(find.text('Pago por revisar (1)'));
    await _drenar(tester, vueltas: 4);
    await tester.tap(find.text('Ver todos los invitados'));
    await _drenar(tester, vueltas: 4);
    // La ventana de test es baja (640) y la lista se queda
    // en ~200 px tras la cabecera: la tarjeta de Beto no
    // se construye sin rodar la lista de verdad (hay otro
    // Scrollable en la cabecera y scrollUntilVisible rueda
    // ese). Se arrastra sobre el centro del ListView.
    // Se rueda la lista a su final por la posición misma:
    // en esta ventana baja, los arrastres del arnés sobre
    // la lista no llegaban a moverla (comprobado: píxeles
    // siempre 0) — lo que se verifica aquí es el filtro,
    // no el gesto.
    final estadoLista = tester.state<ScrollableState>(
        find.byType(Scrollable).last);
    estadoLista.position
        .jumpTo(estadoLista.position.maxScrollExtent);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Beto Ruiz'), findsOneWidget,
        reason: 'al soltar el filtro, la caché entera vuelve');
    // Filtro del SERVIDOR sin conexión: no finge el cambio.
    await tester.tap(find.text('Todos (2)'));
    await _drenar(tester, vueltas: 4);
    await tester.tap(find.text('Plus (1)'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(seconds: 1));
      if (find
          .textContaining('los filtros necesitan conexión')
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    expect(
        find.textContaining('los filtros necesitan conexión'),
        findsOneWidget,
        reason: 'la hoja lo dice en vez de fingir el filtro');
    expect(find.text('Ana Torres'), findsOneWidget);
    await tester.drag(
        find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Beto Ruiz'), findsOneWidget,
        reason: 'la vista no cambió: sigue la guardada');
    expect(tester.takeException(), isNull);
    await _asentar(tester);
  });
}
