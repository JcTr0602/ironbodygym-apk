// test/gest_act_r8_delta_ux_test.dart (Gestion)
// PORTE 1.43: espejo del act_r8_delta_ux de Clientes
// adaptado a Gestion — la UX de la via ligera en las 3
// puertas: banda coherente con su boton (N-13), ventana
// con el tamano ligero solo cuando el predicado lo
// confirma, pantalla con UN boton primario ligero +
// secundaria completa, fase parcheListo, la pregunta de
// la caida en datos con el tamano real y los textos de
// error normalizados (N-14, que aqui nace corregido).
// SIN invitado, SIN guarda de entreno, SIN WhatsApp y
// SIN Firebase (rectificacion de Jc, 2026-12-03): el
// respaldo real: la completa en la misma pantalla (1.45; fuera el pie del ZIP).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_controlador.dart';
import 'package:ironbody_gym/actualizador_descarga.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';
import 'package:ironbody_gym/actualizador_nativo.dart';
import 'package:ironbody_gym/actualizador_telemetria.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';
import 'package:ironbody_gym/ui/banda_actualizacion.dart';
import 'package:ironbody_gym/version_aviso.dart';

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

const _veredicto = VeredictoVersionGestion(
  estado: 'recomendada',
  instalada: '1.43.0',
  ultima: '1.44.0',
);

// Tamaños «de verdad» para que los MB pintados sean
// los del diseño: APK 130,0 MB, parche 6,6 MB.
const _tamApk = 136314880;
const _tamParche = 6920602;
const _shaParche =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _shaOrigen =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Widget _envolver(Widget hijo) => MaterialApp(
      home: Scaffold(body: hijo),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory soporte;
  late Directory raiz;
  late List<int> bytesApk;

  OfertaActualizacion oferta() => OfertaActualizacion(
        releaseId: 'rel-ux',
        version: '1.44.0',
        versionCode: 43,
        tamanoBytes: _tamApk,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
        parche: const ParcheOferta(
          desdeVersionCode: 41,
          desdeTamanoBytes: 129863987,
          desdeSha256: _shaOrigen,
          tamanoBytes: _tamParche,
          sha256: _shaParche,
          urlDescarga: 'https://example.test/parche.bsdiff',
          etag: 'etag-1',
        ),
      );

  ActualizadorControlador controlador(OfertaActualizacion? o) =>
      ActualizadorControlador(
        fuente: FuenteActualizacionSimple(o),
        puente: PuenteDoble(),
        telemetria: TelemetriaActualizacion(
            directorioRaiz: raiz, hashInstalacion: 'hash'),
        raiz: () async => raiz,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient.streaming((req, body) async =>
              http.StreamedResponse(Stream.value(bytesApk), 200,
                  contentLength: bytesApk.length)),
        ),
      );

  Future<void> esperarTexto(
      WidgetTester tester, String fragmento) async {
    for (var i = 0;
        i < 40 &&
            find.textContaining(fragmento).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
  }

  setUp(() async {
    soporte = await Directory.systemTemp.createTemp('gest_act_r8_ux_');
    raiz = Directory('${soporte.path}/actualizaciones');
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
    final mensajero =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mensajero.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => soporte.path,
    );
    mensajero.setMockMethodCallHandler(
      const MethodChannel('ironbody_gym/actualizador'),
      (call) async {
        switch (call.method) {
          case 'infoInstalada':
            return {
              'paquete': kPaqueteAppGestion,
              'versionCode': 41,
              'certificadoSha256': 'cert-bueno',
            };
          case 'rutaApkInstalada':
            return {
              'ruta': '${soporte.path}/instalada.apk',
              'haySplits': false,
            };
          default:
            return null;
        }
      },
    );
  });

  tearDown(() async {
    final mensajero =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mensajero.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), null);
    mensajero.setMockMethodCallHandler(
        const MethodChannel('ironbody_gym/actualizador'), null);
    if (await soporte.exists()) {
      await soporte.delete(recursive: true);
    }
  });

  testWidgets('banda con ligera: anuncia solo 6,6 MB (N-13)',
      (tester) async {
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: oferta(),
      alTocarActualizar: () {},
      ligeraDisponible: true,
    )));
    expect(find.textContaining('solo 6,6 MB'), findsOneWidget);
    expect(find.textContaining('Pide el ZIP'), findsNothing);
    expect(find.text('Actualizar'), findsOneWidget);
  });

  testWidgets('banda con oferta sin ligera: tamaño completo, '
      'nunca «pide» junto al botón', (tester) async {
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: oferta(),
      alTocarActualizar: () {},
      ligeraDisponible: false,
    )));
    expect(find.textContaining('130,0 MB'), findsOneWidget);
    expect(find.textContaining('pide'), findsNothing);
  });

  testWidgets('ventana con ligera: botón con el tamaño ligero',
      (tester) async {
    await tester.pumpWidget(_envolver(Builder(
      builder: (context) => TextButton(
        onPressed: () => mostrarVentanaActualizacionGestion(
            context, _veredicto, oferta(), () {},
            ligera: true),
        child: const Text('abrir'),
      ),
    )));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Actualizar (6,6 MB)'), findsOneWidget);
    expect(find.textContaining('solo bajas 6,6 MB'), findsOneWidget);
  });

  testWidgets('pantalla ofrecida: UN primario ligero y la '
      'completa como secundaria discreta', (tester) async {
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: controlador(oferta()),
      veredicto: _veredicto,
    )));
    await esperarTexto(tester, 'Descargar actualización ligera');
    expect(find.text('Descargar actualización ligera (6,6 MB)'),
        findsOneWidget);
    expect(find.text('Descargar la completa (130,0 MB)'),
        findsOneWidget);
    expect(find.textContaining('te ahorras 123,4 MB'), findsOneWidget);
    // El respaldo de la habitación es el real (la
    // completa en la misma pantalla, 1.45): ni ZIP,
    // ni Firebase ni WhatsApp en texto alguno.
    expect(find.textContaining('la descarga completa en esta misma pantalla'), findsWidgets);
    expect(find.textContaining('ZIP'), findsNothing);
    expect(find.textContaining('Firebase'), findsNothing);
    expect(find.textContaining('WhatsApp'), findsNothing);
  });

  testWidgets('pantalla en parcheListo: preparar sin datos',
      (tester) async {
    final o = oferta();
    final almacen = ActualizacionesRaiz.almacenEn(raiz, 'rel-ux');
    // La siembra con IO va en runAsync (patrón de la
    // casa, r7): en el cuerpo de testWidgets el bucle
    // real no avanza y el await se cuelga.
    await tester.runAsync(() async {
      await almacen.directorio.create(recursive: true);
      await almacen.parcheCompleto
          .writeAsBytes(List<int>.filled(_tamParche, 7));
      await almacen.guardarEstado(EstadoDescarga.deOferta(o).copyWith(
        via: ViaDescarga.parche,
        fase: FaseDescarga.parcheListo,
        parcheSha256: _shaParche,
        parcheSizeBytes: _tamParche,
        parcheDownloadedBytes: _tamParche,
        parcheEtag: 'etag-1',
      ));
    });
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: controlador(o),
      veredicto: _veredicto,
    )));
    await esperarTexto(tester, 'Preparar la actualización');
    expect(find.text('Preparar la actualización'), findsOneWidget);
    expect(find.textContaining('no consume datos'), findsOneWidget);
  });

  testWidgets('caída en datos: pregunta con el tamaño real y '
      'no arranca sola', (tester) async {
    final o = oferta();
    final almacen = ActualizacionesRaiz.almacenEn(raiz, 'rel-ux');
    await tester.runAsync(() => almacen.guardarEstado(
        EstadoDescarga.deOferta(o)
            .copyWith(ultimoError: MarcaCaida.datos)));
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: controlador(o),
      veredicto: _veredicto,
    )));
    await esperarTexto(tester, '¿Descargarla ahora con tus datos?');
    expect(
        find.textContaining('La versión completa es de 130,0 MB'),
        findsOneWidget);
    expect(find.text('Descargar ahora'), findsOneWidget);
    expect(find.text('Esperar al Wi-Fi'), findsOneWidget);
  });

  testWidgets('error normalizado (N-14): «sin_espacio: detalle» '
      'se lee en llano', (tester) async {
    final o = oferta();
    final almacen = ActualizacionesRaiz.almacenEn(raiz, 'rel-ux');
    await tester.runAsync(() => almacen.guardarEstado(
        EstadoDescarga.deOferta(o).copyWith(
          fase: FaseDescarga.error,
          ultimoError: 'sin_espacio: solo quedan 3 MB libres',
        )));
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: controlador(o),
      veredicto: _veredicto,
    )));
    await esperarTexto(tester, 'No hay espacio suficiente');
    expect(find.textContaining('No hay espacio suficiente'),
        findsOneWidget);
    expect(find.textContaining('sin_espacio'), findsNothing);
  });
}
