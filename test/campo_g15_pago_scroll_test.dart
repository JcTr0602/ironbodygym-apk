/// Gestión 1.38 · CAMPO-G15: la hoja de Pago rebota y no
/// deja ver ni copiar los datos de transferencia.
///
/// Reporte de campo de Jc (2026-11-20 19:31, sobre la
/// 1.37.1): en el cobro por transferencia, la tarjeta
/// «Datos para transferir» queda al fondo del diálogo y
/// la fila BPA se ve CORTADA; al intentar bajar la vista
/// arrastrando, el diálogo «vuelve a tirar hacia arriba»
/// y la fila no se puede ni ver entera ni copiar.
///
/// Estructura defectuosa (verificada en código y
/// medida con sondas, logs en la carpeta del carril):
/// el Paso 1 del pago (dialogo_pago.dart) envuelve su
/// contenido en su PROPIO SingleChildScrollView y
/// DialogoApp (componentes.dart, desde 136-282)
/// envuelve el contenido en OTRO SingleChildScrollView.
/// Dos desplazables del mismo eje anidados sin
/// NestedScrollView: el interno recibe altura ilimitada
/// del externo y su ventana mide el contenido ENTERO
/// (sonda: viewport 1241 con maxScrollExtent = 0, un
/// desplazable fantasma) mientras el externo carga con
/// el desborde real (viewport 507, max 734). En el
/// teléfono, el arrastre queda capturado por ese
/// desplazable sin recorrido y la hoja «vuelve a tirar
/// hacia arriba»; en el banco de widgets la arena de
/// gestos resuelve distinto (la sonda midió que el
/// externo SÍ desplaza desde cualquier ancla), así que
/// este test NO reproduce el fallo de campo: es la
/// regresión del RESULTADO — con el arreglo (un solo
/// desplazable, el de DialogoApp) todo el contenido del
/// diálogo es alcanzable arrastrando y la BPA se puede
/// copiar — y caza cualquier vuelta de un contenido
/// inalcanzable en este diálogo.
///
/// El gesto se ensaya en un teléfono de 360×800: abre
/// el diálogo real (pagoDialogo) con un cliente vigente
/// (el aviso verde de la captura, que es lo que hace el
/// diálogo tan alto), con Transferencia elegida, y
/// arrastra hasta traer la fila BPA completa, su botón
/// de copiar y la línea del móvil de confirmación a la
/// vista; al final COPIA el número BPA de verdad.
///
/// Arnés: el de banco_flujos_test.dart (FFI sin isolate,
/// permisos sembrados, pumpAndSettle con diálogos
/// reales).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _sembrarPermisosBanco() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
      'cache_permisos_entrenador_json@',
      jsonEncode({
        'can_cobrar_pagos': true,
        'can_inscribir_clientes': true,
        'can_editar_fichas': true,
        'can_gestionar_turnos': true,
        'can_registrar_gastos': true,
        'can_vender_suplementos': true,
        'can_view_payroll': true,
      }));
  await prefs.setBool('cache_entrenador_activo@', true);
  await prefs.setBool('cache_entrenador_habilitado@', true);
  PermisosEntrenador().limpiar();
  await PermisosEntrenador().cargar();
}

String _isoDentroDe(int dias) {
  final d = DateTime.now().add(Duration(days: dias));
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${dos(d.month)}-${dos(d.day)}';
}

/// BD fresca + ajustes con los datos bancarios del
/// negocio (los mismos de la captura de campo) + cliente
/// 10 vigente en el espejo.
Future<void> _preparar(WidgetTester tester) async {
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SharedPreferences.setMockInitialValues({});
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await _sembrarPermisosBanco();
    await LocalDb.instance.db;
    await LocalDb.instance.setAjustes({
      'tarjeta_bandec': '9224069992732798',
      'tarjeta_bpa': '9205129975185449',
      'movil_confirmacion': '58191577',
      'titular': 'Julio Cesar (Jctr0602) Desarrollador del Sistema',
      'transferencia': 2500,
      // Solo transferencia: el diálogo ABRE ya en ese
      // método (dialogo_pago.dart: metodo inicial =
      // aceptaEfectivo ? efectivo : transferencia) y la
      // tarjeta nace pintada, sin depender del toque al
      // chip — a 360 dp la fila de chips desborda en el
      // banco de widgets (ver _drenarDesbordes).
      'metodos_aceptados': ['transferencia'],
    });
    await LocalDb.instance.upsertMirror('clientes', 10, {
      'id': 10,
      'nombre': 'Cliente Banco',
      'estado': 'activo',
      'pagado_hasta': _isoDentroDe(7),
    }, 1);
  });
}

Widget _host() {
  return MaterialApp(
    home: Builder(
      builder: (ctx) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () => pagoDialogo(ctx, {
              'id': 10,
              'nombre': 'Cliente Banco',
              'estado': 'activo',
              'pagado_hasta': _isoDentroDe(7),
            }),
            child: const Text('cobrar'),
          ),
        ),
      ),
    ),
  );
}

bool _aLaVista(Finder f) => f.hitTestable().evaluate().isNotEmpty;

/// Errores de marco capturados por el registro propio
/// (ver _instalarRegistroErrores): takeException del
/// binding devuelve un AGREGADO («Multiple exceptions»)
/// cuando un mismo frame desborda varias filas, y el
/// agregado no deja afirmar sobre cada error; el
/// registro guarda cada FlutterErrorDetails individual.
final _erroresMarco = <FlutterErrorDetails>[];

/// Envuelve FlutterError.onError registrando cada
/// detalle y REENVIANDO al manejador original (el del
/// binding): la contabilidad del test no cambia.
void _instalarRegistroErrores() {
  final original = FlutterError.onError;
  FlutterError.onError = (detalles) {
    _erroresMarco.add(detalles);
    original?.call(detalles);
  };
  addTearDown(() => FlutterError.onError = original);
}

/// Drena las excepciones toleradas: SOLO desbordes
/// RenderFlex, que a 360 dp en el banco de widgets son
/// un artefacto de la fuente de pruebas (más ancha que
/// la real; en el teléfono de la captura las tres filas
/// caben): la fila «Pagado el» y la de chips de
/// dialogo_pago.dart y la cabecera de la tarjeta en
/// transferencia.dart. Es la adjudicación que ya fijó
/// correccion_campo1_banda_ficha_test.dart para este
/// mismo diálogo. Cualquier otra excepción — suelta o
/// dentro del registro — hace fallar el test.
void _drenarDesbordes(WidgetTester tester) {
  var exc = tester.takeException();
  while (exc != null) {
    final s = '$exc';
    expect(
        s.contains('RenderFlex overflowed') ||
            s.contains('Multiple exceptions'),
        isTrue,
        reason: 'excepción no tolerada en el diálogo: $exc');
    exc = tester.takeException();
  }
  for (final d in _erroresMarco) {
    expect('${d.exception}', contains('RenderFlex overflowed'),
        reason: 'error de marco no tolerado: ${d.exception}');
  }
  _erroresMarco.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // El setUpAll de banco_flujos_test.dart, tal cual:
  // Supabase local de mentira (127.0.0.1:9, no emite
  // sesiones); sin esto, PermisosEntrenador.cargar()
  // revienta al tocar Supabase.instance desde
  // AuthService. Los mocks de app_links y el de
  // SharedPreferences van ANTES de inicializar.
  setUpAll(() async {
    const canalEventos = EventChannel('com.llfbandit.app_links/events');
    const canalMensajes =
        MethodChannel('com.llfbandit.app_links/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(canalEventos,
            MockStreamHandler.inline(onListen: (_, __) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(canalMensajes, (_) async => null);
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() {
    // El portapapeles real no existe en el banco de
    // widgets: se traga la llamada y el aviso «copiado»
    // de la tarjeta es lo que se afirma.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform,
            (MethodCall call) async => null);
  });

  testWidgets(
      'G15: arrastrando se alcanza la fila BPA entera, su '
      'botón de copiar y el móvil de confirmación (360×800)',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.reset());
    _instalarRegistroErrores();

    await _preparar(tester);
    await tester.pumpWidget(_host());
    await tester.tap(find.text('cobrar'));
    await tester.pumpAndSettle();
    _drenarDesbordes(tester);
    expect(find.text('Pago — Cliente Banco'), findsOneWidget);

    // El método de la captura: Transferencia (el diálogo
    // abre ya en él por los ajustes sembrados). La
    // tarjeta de datos nace pintada dentro del diálogo.
    expect(find.text('Datos para transferir'), findsOneWidget);

    // La fila BPA existe en el árbol pero nace bajo el
    // pliegue (como en la captura: cortada al fondo).
    final bpaNumero = find.text('9205 1299 7518 5449');
    expect(bpaNumero, findsOneWidget);
    final movil = find.text('Móvil para confirmar: 58191577');
    expect(movil, findsOneWidget);
    final botonesCopiar = find.byWidgetPredicate((w) =>
        w is IconButton && w.tooltip == 'Copiar número');
    expect(botonesCopiar, findsNWidgets(2));
    final copiarBpa = botonesCopiar.last;

    // El gesto de campo: arrastrar hacia arriba una y
    // otra vez desde el área visible del contenido (el
    // centro de la ventana del desplazable: donde cae el
    // dedo al bajar la hoja). El ancla NO puede ser la
    // cabecera de la tarjeta: en la geometría del banco
    // nace bajo el pliegue y su centro cae fuera de la
    // ventana (no es tocable ni arrastrable hasta que la
    // vista baja; una primera versión de este test la
    // usó de ancla y falló por el ancla, no por el
    // código — consta en el log «antes» del carril).
    // ARGON-RESTO-B (B1): el gesto se ancla en EL
    // desplazable del diálogo y se AFIRMA que hay
    // exactamente uno. Con `.first`, si el fantasma
    // volviera (un segundo SingleChildScrollView dentro
    // del diálogo, el defecto original de G15), el test
    // podría anclarse en el bueno y pasar en falso.
    final ventana = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView));
    expect(ventana, findsOneWidget,
        reason: 'el diálogo de pago tiene UN solo '
            'desplazable: el de DialogoApp');
    var alcanzado = false;
    for (var i = 0; i < 14 && !alcanzado; i++) {
      alcanzado = _aLaVista(bpaNumero) &&
          _aLaVista(copiarBpa) &&
          _aLaVista(movil);
      if (!alcanzado) {
        await tester.drag(ventana, const Offset(0, -260));
        await tester.pumpAndSettle();
        _drenarDesbordes(tester);
      }
    }
    expect(alcanzado, isTrue,
        reason: 'la fila BPA completa, su botón de copiar '
            'y el móvil de confirmación deben poder '
            'traerse a la vista arrastrando el diálogo');

    // Y copiar de verdad: el botón responde al toque y
    // la tarjeta confirma la copia.
    await tester.tap(copiarBpa);
    await tester.pumpAndSettle();
    _drenarDesbordes(tester);
    expect(find.text('Número copiado'), findsOneWidget);

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    _drenarDesbordes(tester);
  });
}
