// test/g151_act_pantalla_textos_test.dart (Gestión 1.51)
// PORTE ACT: pieza 6 (PA-07) de GymCuba 0.6.3, adaptada.
// El error genérico desconocido de la pantalla de
// Gestión prometía «sigue desde donde iba»: con un
// código que no se conoce no se sabe si la reanudación
// conserva lo bajado. El texto ya no lo promete.
import 'dart:io';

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

class PuenteDoble implements PuenteActualizador {
  @override
  Future<InfoApk?> infoInstalada() async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 108,
      certificadoSha256: 'cert-bueno');

  @override
  Future<InfoApk?> infoApk(String ruta) async => const InfoApk(
      paquete: kPaqueteAppGestion,
      versionCode: 109,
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
  testWidgets('error desconocido: no promete seguir desde '
      'donde iba', (tester) async {
    late final Directory tmp;
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    final oferta = OfertaActualizacion(
      releaseId: 'rel-151',
      version: '1.51.0',
      versionCode: 109,
      tamanoBytes: 100 * 1024 * 1024,
      sha256: 'a' * 64,
      urlDescarga: 'https://example.invalid/gestion.apk',
      urlExpiraEn: DateTime.now().toUtc().add(const Duration(hours: 1)),
      estadoRelease: EstadoReleaseRemoto.activa,
    );
    late final ActualizadorControlador controlador;
    await tester.runAsync(() async {
      tmp = await Directory.systemTemp.createTemp('g151_pa07_');
      final almacen =
          ActualizacionesRaiz.almacenEn(tmp, oferta.releaseId);
      await almacen.asegurar();
      await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
          .copyWith(
        fase: FaseDescarga.error,
        ultimoError: 'codigo_raro_del_futuro',
      ));
      controlador = ActualizadorControlador(
        fuente: FuenteActualizacionSimple(oferta),
        puente: PuenteDoble(),
        telemetria: TelemetriaActualizacion(
            directorioRaiz: tmp, hashInstalacion: 'hash'),
        raiz: () async => tmp,
        crearDescargador: () => DescargadorActualizacion(
          cliente: MockClient((_) async => http.Response('', 500)),
        ),
      );
    });
    await tester.pumpWidget(MaterialApp(
      home: ActualizarAppScreen(
        controlador: controlador,
        descubrirOferta: () async =>
            (oferta: oferta, respondio: true),
        alimentarSesion: (_) async {},
      ),
    ));
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      if (find
          .textContaining('La descarga se cortó')
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    expect(find.textContaining('La descarga se cortó'), findsOneWidget);
    expect(find.textContaining('para intentarlo de nuevo'),
        findsOneWidget);
    // La promesa vieja del error genérico, textual (la
    // sección «cómo funciona» sí describe la reanudación
    // real del motor y no es este texto).
    expect(
        find.textContaining('Toca «Reintentar»: sigue desde donde iba'),
        findsNothing);
    await tester.pump(const Duration(seconds: 25));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
