// test/gest_act_r7_ux_test.dart (Gestion)
// PORTE 1.43: espejo del act_r7_ux de Clientes adaptado
// a las puertas de Gestion (P2/P3/P4) — la banda delta
// con oferta ofrece «Actualizar» (y sin oferta queda
// el «Pedir» del VER), la pantalla pinta sus estados
// (sin oferta, ofrecida y lista para instalar tras
// descargar y verificar) y la fila de Ajustes dice el
// estado real. SIN invitado, SIN WhatsApp y SIN
// Firebase en la via delta (rectificacion de Jc,
// 2026-12-03): sin Firebase. 1.45: el respaldo que se dice es el real (la completa en la misma pantalla); fuera el pie del ZIP.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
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
  instalada: '1.42.0',
  ultima: '1.43.0',
);

Widget _envolver(Widget hijo) => MaterialApp(
      home: Scaffold(body: hijo),
    );

void main() {
  late Directory tmp;
  late List<int> bytesApk;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('gest_act_ux_');
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  OfertaActualizacion oferta() => OfertaActualizacion(
        releaseId: 'rel-ux',
        version: '1.43.0',
        versionCode: 43,
        tamanoBytes: bytesApk.length,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert-bueno',
      );

  ActualizadorControlador controlador(OfertaActualizacion? o) =>
      ActualizadorControlador(
        fuente: FuenteActualizacionSimple(o),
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

  testWidgets('banda SIN oferta: el «Pedir» del VER intacto',
      (tester) async {
    await tester.pumpWidget(_envolver(
        const BandaActualizacionGestion(veredicto: _veredicto)));
    expect(find.text('Pedir por WhatsApp'), findsOneWidget);
    expect(find.text('Actualizar'), findsNothing);
  });

  testWidgets('banda CON oferta: «Actualizar» abre la '
      'habitación única', (tester) async {
    var toques = 0;
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: oferta(),
      alTocarActualizar: () => toques++,
    )));
    expect(find.text('Actualizar'), findsOneWidget);
    expect(find.text('Pedir por WhatsApp'), findsNothing);
    await tester.tap(find.text('Actualizar'));
    expect(toques, 1);
  });

  testWidgets('pantalla sin oferta: lo dice y NO pinta '
      'la nota de respaldo (F2E-04: solo con descarga '
      'posible; sin ZIP, sin WhatsApp ni Firebase)',
      (tester) async {
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: controlador(null),
      veredicto: _veredicto,
    )));
    // 1.47 (G147-01): sin una comprobación respondida
    // en la sesión, el héroe ya no afirma «Estás al
    // día» (era la otra cara de ACT-G146-BUSCANDO):
    // dice «Sin comprobar todavía». El respaldo real
    // de esta pantalla no cambia.
    for (var i = 0;
        i < 20 &&
            find
                .textContaining('Sin comprobar todavía')
                .evaluate()
                .isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
    expect(find.textContaining('Sin comprobar todavía'),
        findsOneWidget);
    expect(find.textContaining('Estás al día'), findsNothing);
    // F2E-04 (090-18): la nota de respaldo repetida sin
    // oferta era parte del defecto — sin descarga posible
    // no se pinta.
    expect(find.textContaining('la descarga completa en esta misma pantalla'), findsNothing);
    expect(find.textContaining('ZIP'), findsNothing);
    expect(find.textContaining('WhatsApp'), findsNothing);
    expect(find.textContaining('Firebase'), findsNothing);
  });

  testWidgets('pantalla con oferta: descargar → lista → '
      'Instalar', (tester) async {
    final c = controlador(oferta());
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      controlador: c,
      veredicto: _veredicto,
    )));
    for (var i = 0;
        i < 60 &&
            find
                .textContaining('Versión 1.43.0 disponible')
                .evaluate()
                .isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
    }
    expect(find.textContaining('Versión 1.43.0 disponible'),
        findsOneWidget);
    expect(find.text('Descargar solo con Wi-Fi'), findsOneWidget);
    // La pasada entera (descarga por rangos + verificación
    // + promoción) corre en tiempo real vía runAsync: en
    // la zona falsa de testWidgets el IO real no avanza
    // (el motor ya está probado a fondo en los tests del
    // controlador, con el mismo descargador y verificador).
    await tester.runAsync(() => c.descargarOReanudar());
    // Al volver a la pantalla, su refresco pinta la fase
    // lista desde el estado persistido. La Key fuerza un
    // State nuevo (sin ella el framework reutiliza el
    // anterior y no hay initState: en producción la
    // pantalla se empuja fresca desde la banda).
    await tester.pumpWidget(_envolver(ActualizarAppScreen(
      key: const ValueKey('tras-descarga'),
      controlador: c,
      veredicto: _veredicto,
    )));
    for (var i = 0;
        i < 60 && find.text('Instalar').evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();
    }
    expect(find.text('Instalar'), findsOneWidget);
    expect(find.textContaining('descargada y comprobada'),
        findsOneWidget);
  });

  group('P3 · subtítulo de estado de la fila de Ajustes', () {
    test('sin oferta ni estado y sin comprobar: no afirma «Al día»', () {
      // F2E-01: null/null ya no es «al día» por defecto.
      expect(
          textoEstadoFilaActualizacion(oferta: null, estado: null),
          'Sin comprobar todavía');
    });

    test('sin oferta ni estado, comprobado: Al día', () {
      expect(
          textoEstadoFilaActualizacion(
              oferta: null, estado: null, comprobada: true),
          'Al día');
    });

    test('fase de error o retirada: nunca «Disponible»', () {
      // F2E-01: el error se dice error y la retirada,
      // retirada, aunque haya estado sin oferta.
      final o = oferta();
      EstadoDescarga en(FaseDescarga fase) =>
          EstadoDescarga.deOferta(o).copyWith(fase: fase);
      expect(
          textoEstadoFilaActualizacion(
              oferta: null, estado: en(FaseDescarga.error)),
          'No se pudo comprobar');
      expect(
          textoEstadoFilaActualizacion(
              oferta: null, estado: en(FaseDescarga.revocada)),
          'Versión retirada');
      expect(
          textoEstadoFilaActualizacion(
              oferta: o, estado: en(FaseDescarga.pausada)),
          'Descarga en pausa');
    });

    test('con oferta: Disponible con su versión', () {
      expect(
          textoEstadoFilaActualizacion(
              oferta: oferta(), estado: null),
          'Disponible: la 1.43.0');
    });

    test('las fases se dicen en el vocabulario fijado', () {
      final o = oferta();
      EstadoDescarga en(FaseDescarga fase) =>
          EstadoDescarga.deOferta(o).copyWith(fase: fase);
      expect(
          textoEstadoFilaActualizacion(
              oferta: o, estado: en(FaseDescarga.descargando)),
          'Descargando…');
      expect(
          textoEstadoFilaActualizacion(
              oferta: o, estado: en(FaseDescarga.aplicando)),
          'Preparando…');
      expect(
          textoEstadoFilaActualizacion(
              oferta: o, estado: en(FaseDescarga.verificando)),
          'Preparando…');
      expect(
          textoEstadoFilaActualizacion(
              oferta: o, estado: en(FaseDescarga.lista)),
          'Lista para instalar');
    });
  });
}
