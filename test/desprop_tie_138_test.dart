/// 1.38 · Propuestas DES de la zona TIE, aprobadas por Jc
/// el 2026-11-21 e implementadas en la rama
/// gestion-138-desprop-tie:
///
/// - DES-TI-03: compartir un suplemento sale como TARJETA
///   PÓSTER del lienzo de la casa (logo, foto, nombre,
///   presentación y precio; sin stock), no como foto cruda
///   con texto plano.
/// - DES-TI-04: en el Extracto de compras, el párrafo de
///   reglas se pliega tras «Cómo se calcula» y el período
///   adopta el molde plegado «Período · X»: queda un solo
///   segmento permanente (el de tipo).
/// - DES-TI-05: el precio oficial se dice una vez en la
///   venta (la línea fija bajo «Cantidad y cobro»); la
///   tarjeta del producto conserva nombre y stock.
/// - DES-TI-06: la explicación «solo sincronizadas» del
///   Historial de servicios vive en su estado vacío, no
///   como pie permanente.
/// - DES-TI-07: en Precios y comisión, «Guardar» nace
///   apagado en los grupos limpios y se enciende al primer
///   cambio.
/// - DES-TI-08: en el detalle de una venta protegida, lo
///   de «protegido» se dice una sola vez: el valor del
///   campo CLIENTE con el candado de la casa, sin emoji.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/centro_compras.dart';
import 'package:ironbody_gym/ui/servicios_detalle.dart';
import 'package:ironbody_gym/ui/servicios_historial.dart';
import 'package:ironbody_gym/ui/servicios_precios.dart';
import 'package:ironbody_gym/ui/tarjetas_wa.dart';
import 'package:ironbody_gym/ui/venta_suplemento.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    // 1.50 (corr-cierre): la familia viva de los estilos
    // AppTexto es Manrope desde B5a-11; sin cargarla, el
    // texto cae a la fuente de reserva del host (glifos
    // anchos) y las filas desbordan en falso — el mismo
    // arreglo que P150-C aplicó a diseno_134_capturas y
    // este cierre a lote135_sl7 (G06-8c).
    final loaderManrope = FontLoader('Manrope');
    for (final f in [
      'Manrope-Regular.ttf',
      'Manrope-Medium.ttf',
      'Manrope-SemiBold.ttf',
      'Manrope-Bold.ttf',
      'Manrope-ExtraBold.ttf',
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderManrope.load();
  });

  testWidgets(
      'DES-TI-03 · la tarjeta del producto es un póster: '
      'nombre, presentación y precio, sin stock',
      (tester) async {
    await jornadaPreparar(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaWaProducto(
            nombre: 'Proteína Whey 2 lb',
            presentacion: 'Suero de leche, sabor chocolate',
            precio: 2500,
            moneda: 'CUP',
          ),
        ),
      ),
    ));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('SUPLEMENTO'), findsOneWidget);
    expect(find.text('Proteína Whey 2 lb'), findsOneWidget);
    expect(find.text('Suero de leche, sabor chocolate'),
        findsOneWidget);
    expect(find.text('Precio'), findsOneWidget);
    // El importe del lienzo sale de importeTarjetaWa:
    // miles con punto y espacio duro U+00A0 ante la
    // moneda. (E1-G3: antes los miles iban con espacio
    // duro también.)
    expect(find.text('2.500\u00A0CUP'), findsOneWidget);
    // Sin stock en lo compartido (criterio F4-13/T120).
    expect(find.textContaining('disp.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-04 · Extracto: reglas plegadas y período '
      'plegado tras su botón', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: CentroComprasScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    // El párrafo de reglas NO está desplegado…
    expect(find.text('Cómo se calcula'), findsOneWidget);
    expect(find.textContaining('Las anuladas no suman.'),
        findsNothing);
    // …y sale al tocar su botón.
    await tester.tap(find.text('Cómo se calcula'));
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.textContaining('Las anuladas no suman.'),
        findsOneWidget);

    // Un solo segmento permanente: el de tipo.
    expect(find.byType(SegmentedButton<String>), findsOneWidget);
    // El período vive tras su botón, que nombra el activo.
    // 20×20 T2 · m045-01: el Extracto abre en «Mes» (el mes
    // que se cuadra), no en «Todo» como cuando nació este
    // contrato: el viaje fija el nuevo arranque y recorre
    // Mes → Todo → Mes por la hoja del período.
    expect(find.text('Período · Mes'), findsOneWidget);
    await tester.tap(find.text('Período · Mes'));
    await jornadaDrenar(tester, vueltas: 6);
    await tester.tap(find.widgetWithText(ListTile, 'Todo'));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Período · Todo'), findsOneWidget);
    await tester.tap(find.text('Período · Todo'));
    await jornadaDrenar(tester, vueltas: 6);
    await tester.tap(find.widgetWithText(ListTile, 'Mes'));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.text('Período · Mes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-05 · en la venta, el oficial se dice una '
      'vez: la línea fija; la tarjeta solo da el stock',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: VentaSuplementoScreen(suplemento: {
        'id': 1,
        'nombre': 'Proteína Whey 2 lb',
        'precio_oficial': 2500.0,
        'stock': 5,
        'moneda': 'CUP',
      }),
    ));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('5 disp.'), findsOneWidget);
    // La línea de la tarjeta ya no repite el oficial…
    expect(find.textContaining('Oficial:'), findsNothing);
    // …la referencia fija bajo «Cantidad y cobro» se queda.
    expect(find.textContaining('Precio oficial:'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-06 · Historial de servicios: la explicación '
      'de sincronizadas vive en el estado vacío',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: ServiciosHistorialScreen(esDueno: true, personas: {}),
    ));
    await jornadaDrenar(tester, vueltas: 12);
    expect(find.text('Sin operaciones registradas.'),
        findsOneWidget);
    expect(
        find.text('Solo operaciones sincronizadas: una venta '
            'offline aparece aquí cuando sincroniza.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-07 · Precios: «Guardar» nace apagado y se '
      'enciende al primer cambio', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: ServiciosPreciosScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    final guardars = find.widgetWithText(FilledButton, 'Guardar');
    expect(guardars, findsWidgets);
    for (final e in guardars.evaluate()) {
      expect((e.widget as FilledButton).onPressed, isNull,
          reason: 'todo grupo limpio guarda apagado');
    }
    // El primer campo de precio que se toca enciende
    // exactamente el «Guardar» de su grupo.
    await tester.enterText(find.byType(TextField).first, '700');
    await jornadaDrenar(tester, vueltas: 4);
    var encendidos = 0;
    for (final e in guardars.evaluate()) {
      if ((e.widget as FilledButton).onPressed != null) {
        encendidos++;
      }
    }
    expect(encendidos, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-TI-08 · detalle protegido: una sola mención, '
      'con candado de la casa y sin emoji', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: FilledButton(
              onPressed: () => mostrarDetalleVentaServicio(
                ctx,
                venta: const {
                  'tipo': 'racion',
                  'precio_unitario': 600,
                  'cantidad': 1,
                  'fecha': '2026-11-20',
                  'metodo': 'efectivo',
                },
                pomos: const [],
                yaReversada: false,
                onRevertir: (_) {},
                protegida: true,
              ),
              child: const Text('Abrir detalle'),
            ),
          ),
        ),
      ),
    ));
    await jornadaDrenar(tester, vueltas: 6);
    await tester.tap(find.text('Abrir detalle'));
    await jornadaDrenar(tester, vueltas: 8);

    // La única mención: el valor de CLIENTE, sin emoji.
    expect(find.text('Cliente protegido'), findsOneWidget);
    expect(find.text('Cliente protegido 🔒'), findsNothing);
    // Un solo candado: el de ese valor.
    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    // El importe sigue oculto (X4-04 intacto).
    expect(find.textContaining('600'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ARGON-RESTO-C (C7) · la tarjeta del producto con '
      'la foto CORRUPTA cae al panel de marca, sin error',
      (tester) async {
    await jornadaPreparar(tester);
    jornadaViewport(tester);
    // La E/S real va en runAsync: dentro de la zona
    // falsa del test, un await de disco puede no
    // completar nunca (cuelgue cazado al re-correr
    // bajo contención: timeout de 10 min).
    final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('tie_c7'));
    final rota = File('${dir!.path}/producto_roto.jpg');
    await tester.runAsync(() => rota.writeAsString('esto no es una imagen'));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaWaProducto(
            nombre: 'Proteína Whey 2 lb',
            presentacion: 'Suero de leche, sabor chocolate',
            precio: 2500,
            moneda: 'CUP',
            foto: rota,
          ),
        ),
      ),
    ));
    await jornadaDrenar(tester, vueltas: 6);
    // El panel de marca (el icono de inventario sobre el
    // panel suave): el mismo que pinta sin foto.
    expect(find.byIcon(Icons.inventory_2_rounded),
        findsOneWidget,
        reason: 'la foto que no decodifica cae al panel '
            'de marca vía errorBuilder');
    expect(find.text('Proteína Whey 2 lb'), findsOneWidget);
    expect(tester.takeException(), isNull,
        reason: 'ninguna FlutterError de imagen queda '
            'reportada sin manejar');
  });
}
