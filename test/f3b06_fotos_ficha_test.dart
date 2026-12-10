// F3B-06 (1.48): fotos de la ficha — barra de selección
// al pie con contador centrado y «Eliminar» con palabra;
// visor único con la fecha y el contador centrados abajo,
// el cierre de 48 dp en zona de pulgar y la sync dicha
// solo en el visor y solo si esa foto está pendiente.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

final _png1px = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  setUp(() async {
    docs = await Directory.systemTemp.createTemp('f3b06_docs');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => docs.path);
  });

  test('fotoNubePendienteSync: solo con marca explícita', () {
    expect(fotoNubePendienteSync({'pendiente_sync': true}), isTrue);
    expect(fotoNubePendienteSync({'estado_sync': 'pendiente'}), isTrue);
    expect(fotoNubePendienteSync({'id': '1'}), isFalse);
    expect(fotoNubePendienteSync({'pendiente_sync': false}), isFalse);
  });

  testWidgets('BarraSeleccionFotos: contador centrado y acciones',
      (tester) async {
    var elimino = 0;
    var cancelo = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BarraSeleccionFotos(
            cantidad: 3,
            textoEliminar: 'Eliminar de la nube',
            alEliminar: () => elimino++,
            alCancelar: () => cancelo++,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('3 seleccionadas'), findsOneWidget);
    final centro = tester.getCenter(find.text('3 seleccionadas'));
    expect(centro.dx, closeTo(400, 60));
    await tester.tap(find.text('Eliminar de la nube'));
    await tester.tap(find.text('Cancelar'));
    expect(elimino, 1);
    expect(cancelo, 1);
  });

  testWidgets(
      'visor: fecha y contador abajo, cierre en el pie y sync '
      'solo si la foto está pendiente', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SeccionFotosProgresoNube(
              clienteId: 7,
              cargarFotos: () async => [
                {
                  'id': 'f1',
                  'fecha': '2026-12-01',
                  'pendiente_sync': true,
                },
                {'id': 'f2', 'fecha': '2026-12-03'},
              ],
              descargarFoto: (_) async => _png1px,
              eliminarFoto: (_) async => true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Sin insignias de sync en las miniaturas.
    expect(find.text('Pendiente de sincronizar'), findsNothing);

    // Abrir el visor en la primera foto (la pendiente).
    await tester.ensureVisible(find.text('01/12/2026'));
    await tester.pump();
    await tester.tap(find.text('01/12/2026'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('1 de 2'), findsOneWidget);
    expect(find.text('Pendiente de sincronizar'), findsOneWidget);
    expect(find.byTooltip('Cerrar'), findsOneWidget);
    // El cierre vive en el pie del visor (bajo la foto):
    // su centro está en el tercio inferior del diálogo.
    final cierre = tester.getCenter(find.byTooltip('Cerrar'));
    expect(cierre.dy, greaterThan(300));
    final tamano = tester.getSize(find.byTooltip('Cerrar'));
    expect(tamano.width, greaterThanOrEqualTo(48));
    expect(tamano.height, greaterThanOrEqualTo(48));
  });
}
