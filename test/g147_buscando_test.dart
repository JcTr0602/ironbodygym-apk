// 1.47 · G147-01 (ACT-G146-BUSCANDO): la pantalla de
// Actualizaciones podía quedarse en «Buscando…» sin
// salida — `_comprobarEnFondo` no llevaba try/finally
// y los canales tras el descubrimiento (alimentar la
// sesión, refrescar) iban sin timeout: una excepción
// o un canal colgado dejaban `_comprobando` en true
// para siempre, con el botón deshabilitado y sin
// Reintentar.
//
// Contrato que se fija, etapa por etapa:
// 1. Si alimentar la sesión se CUELGA, al vencer el
//    tope la pantalla sale del «buscando» y pinta el
//    fallo con su Reintentar.
// 2. Si alimentar la sesión LANZA, pasa lo mismo y la
//    excepción no escapa (nada de error sin capturar).
// 3. Camino feliz inyectado: la comprobación completa
//    sella la «Última comprobación» y no pinta fallo.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';

class PuenteDoble implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 41,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 43,
      certificadoSha256: 'cert-bueno');

  @override
  Future<bool> puedeInstalarPaquetes() async => true;

  @override
  Future<bool> abrirAjustesInstalacion() async => true;

  @override
  Future<int?> espacioLibreBytes(String ruta) async => 1 << 40;

  @override
  Future<bool> instalarApk(String ruta) async => true;

  @override
  Future<String> tipoRed() async => 'wifi';
}

void main() {
  late Directory tmp;
  late List<int> bytesApk;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('g147_busc_');
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  ActualizadorControlador controlador() => ActualizadorControlador(
        fuente: FuenteActualizacionSimple(null),
        puente: PuenteDoble(),
        telemetria: TelemetriaActualizacion(
            directorioRaiz: tmp, hashInstalacion: 'hash'),
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async =>
              http.StreamedResponse(Stream.value(bytesApk), 200,
                  contentLength: bytesApk.length)),
        ),
      );

  /// Sondeo con runAsync, al estilo del arnés de la
  /// casa (g145_act_apertura): el refresco hace IO real.
  Future<void> esperarTexto(WidgetTester tester, String texto) async {
    for (var i = 0;
        i < 40 && find.textContaining(texto).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
  }

  Future<({OfertaActualizacion? oferta, bool respondio})>
      descubreSinOferta() async => (oferta: null, respondio: true);

  testWidgets(
      '1 · alimentar la sesión se cuelga: al vencer el tope '
      'la pantalla sale del «buscando» y ofrece Reintentar',
      (tester) async {
    final colgado = Completer<void>();
    await tester.pumpWidget(MaterialApp(
      home: ActualizarAppScreen(
        controlador: controlador(),
        descubrirOferta: descubreSinOferta,
        alimentarSesion: (_) => colgado.future,
        topeTrasDescubrimiento: const Duration(milliseconds: 300),
      ),
    ));
    // Estado visual ÚNICO (G147-01): mientras comprueba
    // sin veredicto, el héroe dice «Buscando
    // actualizaciones…» y la línea de fondo no se
    // duplica con su «Comprobando si hay una versión
    // nueva».
    await esperarTexto(tester, 'Buscando actualizaciones');
    expect(find.textContaining('Buscando actualizaciones'),
        findsOneWidget);
    expect(find.textContaining('Comprobando si hay una versión nueva'),
        findsNothing);
    expect(find.text('Estás al día'), findsNothing);
    // Vence el tope de la etapa: el timeout libera la
    // pantalla aunque el canal siga colgado.
    await tester.pump(const Duration(milliseconds: 350));
    await esperarTexto(tester, 'No se pudo comprobar ahora');
    expect(find.textContaining('No se pudo comprobar ahora'),
        findsOneWidget);
    expect(find.text('Reintentar'), findsWidgets);
    expect(find.textContaining('Buscando actualizaciones'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '2 · alimentar la sesión lanza: la pantalla pinta el '
      'fallo y la excepción no escapa', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ActualizarAppScreen(
        controlador: controlador(),
        descubrirOferta: descubreSinOferta,
        alimentarSesion: (_) async =>
            throw StateError('canal nativo roto'),
        topeTrasDescubrimiento: const Duration(seconds: 5),
      ),
    ));
    await esperarTexto(tester, 'No se pudo comprobar ahora');
    expect(find.textContaining('No se pudo comprobar ahora'),
        findsOneWidget);
    expect(find.text('Reintentar'), findsWidgets);
    expect(find.textContaining('Comprobando si hay una versión nueva'),
        findsNothing);
    // Un solo estado visual: sin veredicto respondido,
    // el héroe no afirma «Estás al día».
    expect(find.text('Sin comprobar todavía'), findsOneWidget);
    expect(find.text('Estás al día'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '3 · camino feliz: la comprobación completa sella la '
      'última comprobación y no pinta fallo', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ActualizarAppScreen(
        controlador: controlador(),
        descubrirOferta: descubreSinOferta,
        alimentarSesion: (_) async {},
        topeTrasDescubrimiento: const Duration(seconds: 5),
      ),
    ));
    await esperarTexto(tester, 'Última comprobación');
    expect(find.textContaining('Última comprobación'), findsOneWidget);
    expect(find.textContaining('No se pudo comprobar ahora'),
        findsNothing);
    expect(find.textContaining('Comprobando si hay una versión nueva'),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
