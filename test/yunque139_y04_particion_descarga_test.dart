/// 1.39 (Yunque Y-04) — cazador: una descarga en vuelo
/// NO aterriza en la partición del cliente equivocado.
///
/// La sección captura la generación a la salida, pero en
/// la base comparaba y escribía contra el cliente
/// VIGENTE al completar: si el dueño pasaba de la ficha
/// de A a la de B (misma sección, didUpdateWidget) con
/// miniaturas de A aún bajando, y las generaciones de
/// ambas particiones coincidían (0 en una sesión
/// fresca), los bytes de A se escribían en
/// fotos_progreso_cache/<B>/<fotoIdDeA>.
///
/// Arnés: el de opt_sync_g4_test.dart (montar dentro de
/// runAsync; la descarga de A queda retenida con un
/// Completer hasta después del cambio de cliente).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_progreso_cache.dart';
import 'package:ironbody_gym/ui/fotos_progreso_nube_ficha.dart';

// PNG transparente de 1×1 (el mismo del arnés G4).
final _png1px = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

FotosProgresoCache get _cache => FotosProgresoCache.instance;

File _archivoDe(Directory base, int clienteId, String fotoId) =>
    File('${base.path}/fotos_progreso_cache/$clienteId/$fotoId');

Future<bool> _esperar(bool Function() cond) async {
  for (var i = 0; i < 100; i++) {
    if (cond()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return cond();
}

void main() {
  late Directory base;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('y04_');
    _cache.dirBasePruebas = base;
    _cache.maxBytesPruebas = null;
  });

  tearDown(() async {
    _cache.dirBasePruebas = null;
    _cache.maxBytesPruebas = null;
    try {
      await base.delete(recursive: true);
    } catch (_) {}
  });

  /// Monta la sección DENTRO de runAsync (patrón del
  /// arnés G4: bajo el reloj falso la cadena se congela).
  Future<void> montar(WidgetTester tester, Widget w) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(w);
      await Future<void>.delayed(
          const Duration(milliseconds: 400));
      await tester.pump();
    });
    await tester.pump();
  }

  testWidgets(
      'Y-04 · la descarga de A que completa tras pasar a '
      'B aterriza en la partición de A, no en la de B',
      (tester) async {
    final retenida = Completer<Uint8List?>();
    var descargasA = 0;
    Future<Uint8List?> descargarA(String id) {
      descargasA++;
      return retenida.future;
    }

    Widget seccion(int clienteId, String fotoId,
            Future<Uint8List?> Function(String) descargar) =>
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SeccionFotosProgresoNube(
                // MISMA key: la sección (y su State, con
                // la descarga en vuelo) se reutiliza para
                // el otro cliente — didUpdateWidget.
                key: const Key('seccion'),
                clienteId: clienteId,
                cargarFotos: () async => [
                  {'id': fotoId, 'fecha': '2026-11-01'},
                ],
                descargarFoto: descargar,
              ),
            ),
          ),
        );

    // Ficha de A: su miniatura queda bajando (retenida).
    await montar(tester, seccion(801, 'de-a', descargarA));
    await tester.runAsync(() async {
      expect(await _esperar(() => descargasA == 1), isTrue,
          reason: 'control: la descarga de A está en vuelo');
    });

    // El dueño pasa a la ficha de B con la de A en vuelo.
    await montar(
        tester, seccion(802, 'de-b', (_) async => _png1px));
    await tester.runAsync(() async {
      expect(
          await _esperar(
              () => _archivoDe(base, 802, 'de-b').existsSync()),
          isTrue,
          reason: 'control: la foto de B aterrizó en su '
              'partición');
    });

    // AHORA completa la descarga que salió para A.
    retenida.complete(_png1px);
    await tester.runAsync(() async {
      await Future<void>.delayed(
          const Duration(milliseconds: 400));
    });

    await tester.runAsync(() async {
      expect(_archivoDe(base, 802, 'de-a').existsSync(), isFalse,
          reason: 'los bytes de A NO aterrizan en la '
              'partición de B aunque las generaciones '
              'coincidan numéricamente');
      expect(_archivoDe(base, 801, 'de-a').existsSync(), isTrue,
          reason: 'aterrizan en la partición de A, que es '
              'la suya: al volver a su ficha, la foto sale '
              'de disco sin red');
    });
  });
}
