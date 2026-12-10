// test/g147_anillo_test.dart — 1.47 · G147-02
// (variante A «el anillo», módulo portable §6 + foto
// única de progreso).
//
// Qué se prueba:
// · El módulo portable pinta el % de la foto, la ruta,
//   la fila de datos y la línea de estado; sin % no
//   pinta cifra (indeterminado) y la pausa va atenuada.
// · La foto: el % entero se trunca y se acota a 99
//   mientras no se complete (sin 100 % falso); sin
//   total no hay %; con la red estancada (≥ 4 s sin
//   bytes nuevos) la velocidad y la ETA son null.
// · El estimador rastrea el último avance y expone el
//   estancamiento; reiniciar() lo olvida todo.
// · La pantalla, con una pausa persistida a medias
//   por la vía del parche, amanece con el héroe en
//   pausa fijo en el % persistido (sin barrer desde 0).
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
import 'package:ironbody_gym/estimador_descarga.dart';
import 'package:ironbody_gym/foto_progreso.dart';
import 'package:ironbody_gym/ui/actualizar_app_screen.dart';
import 'package:ironbody_gym/ui/tarjeta_descarga_heroe.dart';

const _temaPrueba = TemaTarjetaDescarga(
  superficie: Color(0xFF10241E),
  anillo: Color(0xFF35D0A5),
  texto: Color(0xFFF2F2F2),
  textoSecundario: Color(0xFF9E9E9E),
  ruta: Color(0xFF35D0A5),
);

void main() {
  group('G147-02 · el módulo portable del anillo', () {
    testWidgets('pinta la foto: %, ruta, datos y línea',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TarjetaDescargaHeroe(
            datos: DatosTarjetaDescarga(
              titular: 'Descargando el parche',
              ruta: 'Gestión 1.46.0 → 1.47.0 · Te ahorras 95 MB',
              porcentajeEntero: 50,
              pieAnillo: 'descargado',
              datos: [
                ('Descargado', '2,0 MB de 4,0 MB'),
                ('Velocidad', '~120 KB/s'),
                ('Queda', 'Quedan unos 17 s'),
              ],
              lineaEstado: 'Esperando respuesta de la red…',
            ),
            tema: _temaPrueba,
          ),
        ),
      ));
      expect(find.text('Descargando el parche'), findsOneWidget);
      expect(find.text('50 %'), findsOneWidget);
      expect(find.textContaining('Te ahorras 95 MB'), findsOneWidget);
      expect(find.text('Descargado'), findsOneWidget);
      expect(find.text('2,0 MB de 4,0 MB'), findsOneWidget);
      expect(find.text('Velocidad'), findsOneWidget);
      expect(find.text('Queda'), findsOneWidget);
      expect(find.text('Esperando respuesta de la red…'),
          findsOneWidget);
      // Un solo protagonista: un único anillo.
      expect(find.byType(AnilloProgresoActualizacion),
          findsOneWidget);
    });

    testWidgets('sin porcentaje no pinta cifra (indeterminado)',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: TarjetaDescargaHeroe(
            datos: DatosTarjetaDescarga(
              titular: 'Preparando la actualización',
              pieAnillo: 'preparado',
            ),
            tema: _temaPrueba,
          ),
        ),
      ));
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('preparado'), findsOneWidget);
    });
  });

  group('G147-02 · la foto única de progreso', () {
    EstadoDescarga estado({
      int bajados = 0,
      int total = 4000,
      FaseDescarga fase = FaseDescarga.descargando,
    }) {
      return EstadoDescarga(
        releaseId: 'rel-9',
        versionCode: 109,
        sizeBytes: total,
        sha256: 'x',
        fase: fase,
        downloadedBytes: bajados,
      );
    }

    test('el % se trunca y se acota a 99; el 100 solo completo',
        () {
      final est = EstimadorDescarga();
      final ahora = DateTime(2026, 12, 6, 12);
      FotoProgresoActualizacion foto(int b, int t) =>
          FotoProgresoActualizacion.desde(
              estado: estado(bajados: b, total: t),
              estimador: est,
              ahora: ahora);
      expect(foto(2000, 4000).porcentajeEntero, 50);
      expect(foto(3999, 4000).porcentajeEntero, 99);
      expect(foto(4000, 4000).porcentajeEntero, 100);
      expect(foto(10, 0).porcentajeEntero, isNull);
    });

    test('con la red estancada la foto anula velocidad y ETA',
        () {
      final est = EstimadorDescarga();
      final t0 = DateTime(2026, 12, 6, 12);
      est.registrar(t0, 0);
      est.registrar(t0.add(const Duration(seconds: 3)), 3000);
      final viva = FotoProgresoActualizacion.desde(
          estado: estado(bajados: 3000),
          estimador: est,
          ahora: t0.add(const Duration(seconds: 4)));
      expect(viva.redEstancada, isFalse);
      expect(viva.bytesPorSegundo, isNotNull);
      final muerta = FotoProgresoActualizacion.desde(
          estado: estado(bajados: 3000),
          estimador: est,
          ahora: t0.add(const Duration(seconds: 8)));
      expect(muerta.redEstancada, isTrue);
      expect(muerta.bytesPorSegundo, isNull);
      expect(muerta.eta, isNull);
    });

    test('el estimador rastrea el avance y reiniciar lo olvida',
        () {
      final est = EstimadorDescarga();
      final t0 = DateTime(2026, 12, 6, 12);
      expect(est.ultimoAvanceEn, isNull);
      est.registrar(t0, 100);
      est.registrar(t0.add(const Duration(seconds: 2)), 100);
      // Sin bytes nuevos, el avance sigue en t0.
      expect(est.ultimoAvanceEn, t0);
      expect(
          est.redEstancada(t0.add(const Duration(seconds: 4))),
          isTrue);
      est.registrar(t0.add(const Duration(seconds: 5)), 250);
      expect(est.ultimoAvanceEn,
          t0.add(const Duration(seconds: 5)));
      est.reiniciar();
      expect(est.ultimoAvanceEn, isNull);
      expect(est.bytesPorSegundo(), isNull);
    });
  });

  group('G147-02 · la pausa amanece en el héroe', () {
    testWidgets(
        'pausa persistida a medias: el anillo amanece fijo en su %',
        (tester) async {
      // TODA la E/S real (crear el temporal, sembrar el
      // almacén) va dentro de runAsync: el cuerpo de
      // testWidgets corre en la zona falsa y un await
      // de disco ahí no completa jamás.
      late final Directory tmp;
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final oferta = OfertaActualizacion(
        releaseId: 'rel-109',
        version: '1.47.0',
        versionCode: 109,
        tamanoBytes: 100 * 1024 * 1024,
        sha256: 'a' * 64,
        esObligatoria: false,
        urlDescarga: 'https://example.invalid/gestion.apk',
        urlExpiraEn:
            DateTime.now().toUtc().add(const Duration(hours: 1)),
        estadoRelease: EstadoReleaseRemoto.activa,
        parche: ParcheOferta(
          desdeVersionCode: 108,
          desdeTamanoBytes: 90 * 1024 * 1024,
          desdeSha256: 'c' * 64,
          tamanoBytes: 4000,
          sha256: 'b' * 64,
          urlDescarga: 'https://example.invalid/parche.bin',
          urlExpiraEn:
              DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );
      // La foto persistida: pausa por la vía del parche
      // con 2.000 de 4.000 bytes y el parcial en disco.
      late final ActualizadorControlador controlador;
      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp('g147_anillo_');
        final almacen =
            ActualizacionesRaiz.almacenEn(tmp, oferta.releaseId);
        await almacen.asegurar();
        await almacen.parcheParcial
            .writeAsBytes(List<int>.filled(2000, 7));
        await almacen.guardarEstado(EstadoDescarga.deOferta(oferta)
            .copyWith(
          fase: FaseDescarga.pausada,
          via: ViaDescarga.parche,
          parcheSizeBytes: 4000,
          parcheSha256: 'b' * 64,
          parcheDownloadedBytes: 2000,
        ));
        controlador = ActualizadorControlador(
          fuente: FuenteActualizacionSimple(oferta),
          puente: PuenteDobleAnillo(),
          telemetria: TelemetriaActualizacion(
              directorioRaiz: tmp, hashInstalacion: 'hash'),
          raiz: () async => tmp,
          crearDescargador: () => DescargadorActualizacion(
            cliente: MockClient(
                (_) async => http.Response('', 500)),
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
      // La pantalla reconcilia contra el almacén real
      // (E/S de verdad): se sondea hasta que la pausa
      // se pinta, sin temporizadores falsos.
      var pinta = false;
      for (var i = 0; i < 60 && !pinta; i++) {
        await tester.runAsync(() =>
            Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        pinta = find.text('Descarga en pausa').evaluate().isNotEmpty;
      }
      expect(pinta, isTrue,
          reason: 'la pausa persistida debe pintarse');
      expect(find.text('50 %'), findsOneWidget);
      expect(find.text('en pausa'), findsOneWidget);
      expect(find.text('Descargado'), findsOneWidget);
      // 1.48 (P-GES-93 · B08-P16): en pausa no hay
      // velocidad ni ETA vivas — sus filas YA NO se
      // pintan con «—» (pin de la 1.47 actualizado con
      // la cita de la pieza que lo deroga).
      expect(find.text('Velocidad'), findsNothing);
      expect(find.text('Queda'), findsNothing);
      expect(find.text('—'), findsNothing);
      // Cierre limpio: se drena el tiempo falso (los
      // topes de la comprobación de fondo son
      // temporizadores de 20 s en la zona falsa) y se
      // desmonta la pantalla para que no quede ningún
      // temporizador pendiente al verificar el test.
      await tester.pump(const Duration(seconds: 25));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}

/// El puente de plataforma en doble (la instalada es
/// la 108; la oferta, la 109).
class PuenteDobleAnillo implements PuenteActualizador {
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
