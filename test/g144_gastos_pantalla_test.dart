// 1.44 · Gastos (G-02/G-04/G-05/G-08): la pantalla se ve
// por mes con su total sin anulados, el anulado se pinta
// tachado, los fijos del mes en curso avisan sin
// registrarse solos y el buscador corre sobre todo el
// historial. La lista de categorías de la app es la
// misma que valida el puente.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/admin_secciones.dart';
import 'package:ironbody_gym/ui/dialogo_gasto.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Map<String, dynamic> _gasto(
  int id,
  String fecha,
  String concepto,
  double monto, {
  String categoria = 'Otros',
  String metodo = 'efectivo',
  String? nota,
  bool anulado = false,
}) =>
    {
      'id': id,
      'fecha': fecha,
      'concepto': concepto,
      'monto': monto,
      'categoria': categoria,
      'metodo': metodo,
      'nota': nota,
      'anulado': anulado,
      if (anulado) 'anulado_motivo': 'se registró dos veces',
    };

void main() {
  // _abrirGasto consulta AuthService().isOwner, que lee la
  // sesión de Supabase: sin inicializar, el acceso revienta
  // antes de abrir la hoja (patrón de la casa en los tests
  // de pantalla: inicializar con una URL muerta).
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
        url: 'http://127.0.0.1:9', publishableKey: 'dummy');
  });

  test('las categorías de la app son las del puente (lista cerrada)',
      () {
    expect(
        kCategoriasGasto,
        [
          'Renta',
          'Limpieza',
          'Mantenimiento',
          'Trámites',
          'Recargas',
          'Compras',
          'Otros',
        ]);
  });

  group('SeccionGastosScreen', () {
    late String prefActual;
    late String prefAnterior;

    setUp(() {
      final hoy = ahoraHabana();
      prefActual =
          '${hoy.year.toString().padLeft(4, '0')}-${hoy.month.toString().padLeft(2, '0')}';
      final ant = DateTime(hoy.year, hoy.month - 1);
      prefAnterior =
          '${ant.year.toString().padLeft(4, '0')}-${ant.month.toString().padLeft(2, '0')}';
    });

    Future<void> montar(
        WidgetTester tester, List<Map<String, dynamic>> gastos,
        {Future<void> Function({String? categoriaInicial})?
            onAgregarGasto}) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTema.oscuro(),
        home: SeccionGastosScreen(
          getGastos: () => gastos,
          onAgregarGasto:
              onAgregarGasto ?? ({String? categoriaInicial}) async {},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('el mes en curso: total sin anulados y fijos que faltan',
        (tester) async {
      await montar(tester, [
        _gasto(1, '$prefActual-03', 'Compra de proteína', 5000,
            categoria: 'Compras'),
        _gasto(2, '$prefActual-04', 'Renta duplicada', 20000,
            categoria: 'Renta', anulado: true),
        _gasto(3, '$prefAnterior-15', 'Renta del mes pasado', 20000,
            categoria: 'Renta'),
      ]);
      // Solo se ve el mes en curso.
      expect(find.text('Compra de proteína'), findsOneWidget);
      expect(find.text('Renta duplicada'), findsOneWidget);
      expect(find.text('Renta del mes pasado'), findsNothing);
      // El total del mes no cuenta el anulado: 5.000.
      expect(find.text('5.000 CUP'), findsWidgets);
      expect(find.text('25.000 CUP'), findsNothing);
      // Fijos: la renta válida NO está (la de este mes
      // está anulada) → su aviso sale. 1.45
      // (GASTOS-FIJO-LINEAS): la recarga de líneas ya NO
      // es un fijo recordado — su aviso no existe.
      expect(find.text('Falta registrar la renta de este mes'),
          findsOneWidget);
      expect(
          find.text('Falta registrar la recarga de líneas de este mes'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '1.45 BOTON-DUP: mes vacío con historial — un solo '
        'botón de crear, el permanente', (tester) async {
      await montar(tester, [
        _gasto(3, '$prefAnterior-15', 'Renta del mes pasado', 20000,
            categoria: 'Renta'),
      ]);
      // El mes en curso está vacío y hay historial: el
      // estado vacío explica sin botón y la única vía
      // es «Agregar gasto».
      expect(find.text('Sin gastos en este mes'), findsOneWidget);
      expect(find.text('Registrar gasto'), findsNothing);
      expect(find.text('Agregar gasto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '1.45 BOTON-DUP: sin historial alguno, el botón '
        'permanente también está', (tester) async {
      await montar(tester, const []);
      expect(find.text('Sin gastos en este mes'), findsOneWidget);
      expect(find.text('Registrar gasto'), findsNothing);
      expect(find.text('Agregar gasto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '1.45 AVISO-RENTA: el «Registrar» del aviso de la '
        'renta pide su categoría preseleccionada',
        (tester) async {
      String? pedida = 'sin-tocar';
      await montar(tester, [
        _gasto(1, '$prefActual-03', 'Compra de proteína', 5000,
            categoria: 'Compras'),
      ], onAgregarGasto: ({String? categoriaInicial}) async {
        pedida = categoriaInicial;
      });
      expect(find.text('Falta registrar la renta de este mes'),
          findsOneWidget);
      await tester.tap(find.text('Registrar'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(pedida, 'Renta');
      expect(tester.takeException(), isNull);
    });

    testWidgets('con la renta registrada, su aviso no sale',
        (tester) async {
      await montar(tester, [
        _gasto(1, '$prefActual-01', 'Renta del local', 20000,
            categoria: 'Renta', metodo: 'transferencia'),
        _gasto(2, '$prefActual-05', 'Recarga de líneas', 1500,
            categoria: 'Recargas'),
      ]);
      expect(find.text('Falta registrar la renta de este mes'),
          findsNothing);
      expect(
          find.text('Falta registrar la recarga de líneas de este mes'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('el buscador encuentra en cualquier mes por nota',
        (tester) async {
      await montar(tester, [
        _gasto(1, '$prefActual-03', 'Compra de proteína', 5000,
            categoria: 'Compras'),
        _gasto(2, '$prefAnterior-15', 'Pago del local', 20000,
            categoria: 'Renta', nota: 'local de Gutierrez'),
      ]);
      await tester.enterText(
          find.byType(TextField).first, 'Gutierrez');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Pago del local'), findsOneWidget);
      expect(find.text('Compra de proteína'), findsNothing);
      expect(find.text('Resultados de la búsqueda'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tocar una fila abre su hoja con el resumen',
        (tester) async {
      await montar(tester, [
        _gasto(7, '$prefActual-03', 'Compra de proteína', 5000,
            categoria: 'Compras', nota: 'para la vitrina'),
      ]);
      // La fila queda bajo el pliegue en la ventana del
      // test (las filas miden mucho con la fuente del
      // arnés): se rueda la lista hasta ella antes de
      // tocar — el toque a ciegas no aterrizaba.
      final estadoLista = tester
          .state<ScrollableState>(find.byType(Scrollable).first);
      estadoLista.position
          .jumpTo(estadoLista.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Compra de proteína'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('«para la vitrina»'), findsOneWidget);
      expect(find.text('Editar gasto'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
