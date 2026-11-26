/// Auditoría de diseño 1.38 · Zona TIE (Tienda/Suplementos/
/// Servicios) — tests de las correcciones DES-TI-01 y
/// DES-TI-02.
///
/// - DES-TI-01 (reglas 1 y 7): la ficha del suplemento ya
///   no compone nombre y precio SOBRE la foto (velo con
///   degradado) ni la portada ocupa 300 dp: la portada
///   mide 220 dp, no hay degradado en la pantalla y el
///   nombre y el precio se leen en el cuerpo, sobre la
///   superficie limpia, sin desplazar.
/// - DES-TI-02 (regla 4): el Historial de ventas no pinta
///   su tarjeta de totales en cero: sin ventas no hay
///   «Total CUP»; con una venta sembrada, la tarjeta
///   aparece con su total.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/detalle_suplemento.dart';
import 'package:ironbody_gym/ui/historial_ventas.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'DES-TI-01 · ficha sin velo: portada de 220 dp, sin '
      'degradado y nombre/precio en el cuerpo', (tester) async {
    await jornadaPreparar(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: DetalleSuplementoScreen(
        suplemento: {
          'id': 21,
          'nombre': 'Creatina Diseño',
          'precio_oficial': 3500,
          'stock': 5,
          'activo': 1,
          'moneda': 'CUP',
        },
        categoriaNombre: 'Creatinas',
      ),
    ));
    await jornadaDrenar(tester, vueltas: 10);

    // Sin foto, la portada es el marcador compartido: su
    // alto es 220 dp (antes 300, ~la mitad de la pantalla).
    final portada = find.byType(PlaceholderSuplemento);
    expect(portada, findsOneWidget);
    expect(tester.getSize(portada).height, 220);

    // El velo que componía texto sobre la foto ya no existe:
    // ningún degradado GRAFITO (el suyo, negro 0→0.9) en la
    // pantalla. La primera versión de esta aserción prohibía
    // TODO degradado y cazaba el naranja legítimo del botón
    // primario de la casa (componentes.dart): se acota al
    // velo, que es lo que DES-TI-01 retiró — en
    // detalle_suplemento.dart ya no queda ningún Gradient.
    final conVelo = find.byWidgetPredicate((w) {
      if (w is! DecoratedBox || w.decoration is! BoxDecoration) {
        return false;
      }
      final g = (w.decoration as BoxDecoration).gradient;
      if (g is! LinearGradient) return false;
      return g.colors
          .any((c) => c.r < 0.25 && c.g < 0.25 && c.b < 0.25);
    });
    expect(conVelo, findsNothing);

    // Nombre y precio se leen en el cuerpo sin desplazar.
    // El nombre también titula el AppBar (anatomía de la
    // pantalla, no el velo): lo que DES-TI-01 afirma es el
    // título DEL CUERPO (AppTexto.titulo, 18/w700), único.
    final nombreCuerpo = find.byWidgetPredicate((w) =>
        w is Text &&
        w.data == 'Creatina Diseño' &&
        w.style?.fontSize == 18 &&
        w.style?.fontWeight == FontWeight.w700);
    expect(nombreCuerpo, findsOneWidget);
    // E1-G3: desde 1.39 (G-A-37) el precio del cuerpo va
    // con fmtPrecioCasa: miles con punto y decimales con
    // coma («3.500,00»), no el «3500.00» crudo de antes.
    expect(find.text('3.500,00 CUP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-02 · historial vacío: no hay tarjeta de '
      'totales en cero', (tester) async {
    await jornadaPreparar(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: HistorialVentasScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 10);

    expect(find.text('Sin ventas registradas'), findsOneWidget);
    expect(find.text('Total CUP'), findsNothing);
    expect(find.text('Total USD'), findsNothing);
  });

  testWidgets(
      'DES-TI-02 · con una venta, la tarjeta de totales '
      'aparece con su total', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('suplementos', 1, {
        'id': 1,
        'nombre': 'Creatina Diseño',
        'precio_oficial': 3500.0,
      }, 1);
      await LocalDb.instance.upsertMirror('ventas_suplementos', 1, {
        'id': 1,
        'suplemento_id': 1,
        'precio': 3500.0,
        'cantidad': 1,
        'moneda': 'CUP',
        'total': 3500.0,
        'comprador_nombre': 'Cliente Banco',
        'registrado_por_nombre': 'Jc',
        'fecha': '2026-11-20',
      }, 1);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: HistorialVentasScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 10);

    expect(find.text('Total CUP'), findsOneWidget);
    expect(find.text('3500 CUP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
