// test/g151_act_banda_rancia_test.dart (Gestión 1.51)
// PORTE ACT: pieza 2 de GymCuba 0.6.3 (A-04, banda rancia)
// adaptada a BandaActualizacionGestion. Al cambiar la
// oferta, la banda reutilizaba la evaluación de vía
// ligera de la oferta ANTERIOR: anunciaba «solo X» de la
// release vieja aplicado a la nueva en el primer pintado.
// La cura anula la evaluación al cambiar la clave
// (releaseId:sha del parche, o null sin parche).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_estado.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';
import 'package:ironbody_gym/ui/banda_actualizacion.dart';
import 'package:ironbody_gym/version_aviso.dart';

const _veredicto = VeredictoVersionGestion(
  estado: 'recomendada',
  instalada: '1.50.0',
  ultima: '1.51.0',
  minima: '1.40.0',
);

const _tamApk = 136314880; // 130,0 MB
const _tamParche = 6920602; // 6,6 MB
const _tamParcheC = 3100000; // 3,0 MB

Widget _envolver(Widget hijo) => MaterialApp(
      home: Scaffold(body: hijo),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory soporte;
  late List<int> bytesApk;

  OfertaActualizacion ofertaA() => OfertaActualizacion(
        releaseId: 'rel-a',
        version: '1.51.0',
        versionCode: 113,
        tamanoBytes: _tamApk,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert',
        parche: const ParcheOferta(
          desdeVersionCode: 41,
          desdeTamanoBytes: 129863987,
          desdeSha256:
              'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          tamanoBytes: _tamParche,
          sha256:
              'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          urlDescarga: 'https://example.test/parche.bsdiff',
          etag: 'etag-1',
        ),
      );

  OfertaActualizacion ofertaSinParche() => OfertaActualizacion(
        releaseId: 'rel-b',
        version: '1.51.0',
        versionCode: 113,
        tamanoBytes: _tamApk,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert',
      );

  // Parche de OTRO origen (desde 99; la instalada es la
  // 41): el predicado da false, pero su tamaño es
  // distinto para poder cazar el anuncio rancio.
  OfertaActualizacion ofertaC() => OfertaActualizacion(
        releaseId: 'rel-c',
        version: '1.52.0',
        versionCode: 114,
        tamanoBytes: _tamApk,
        sha256: sha256.convert(bytesApk).toString(),
        urlDescarga: 'https://example.test/app.apk',
        urlExpiraEn: DateTime.now().add(const Duration(hours: 1)),
        certificadoSha256: 'cert',
        parche: const ParcheOferta(
          desdeVersionCode: 99,
          desdeTamanoBytes: 129863987,
          desdeSha256:
              'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
          tamanoBytes: _tamParcheC,
          sha256:
              'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
          urlDescarga: 'https://example.test/parche-c.bsdiff',
          etag: 'etag-2',
        ),
      );

  Future<void> esperarTexto(
      WidgetTester tester, String fragmento) async {
    for (var i = 0;
        i < 40 && find.textContaining(fragmento).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
    }
  }

  setUp(() async {
    soporte = await Directory.systemTemp.createTemp('g151_banda_');
    bytesApk = List<int>.generate(4000, (i) => (i * 3) % 241);
    ActualizacionesRaiz.reiniciarCacheRaizParaTests();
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
              'certificadoSha256': 'cert',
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
    ActualizacionesRaiz.reiniciarCacheRaizParaTests();
    if (await soporte.exists()) {
      await soporte.delete(recursive: true);
    }
  });

  testWidgets('la banda evalúa la oferta A como ligera (solo 6,6 MB)',
      (tester) async {
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: ofertaA(),
      alTocarActualizar: () {},
    )));
    await esperarTexto(tester, 'solo 6,6 MB');
    expect(find.textContaining('solo 6,6 MB'), findsOneWidget);
  });

  testWidgets('al pasar a una oferta SIN parche, la banda no '
      'anuncia la ligera anterior', (tester) async {
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: ofertaA(),
      alTocarActualizar: () {},
    )));
    await esperarTexto(tester, 'solo 6,6 MB');
    expect(find.textContaining('solo 6,6 MB'), findsOneWidget);
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: ofertaSinParche(),
      alTocarActualizar: () {},
    )));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('solo 6,6 MB'), findsNothing);
    expect(find.textContaining('130,0 MB'), findsOneWidget);
  });

  testWidgets('al pasar a otra oferta con parche NO ligero, la '
      'banda no anuncia su tamaño como ligero ni en el primer '
      'pintado', (tester) async {
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: ofertaA(),
      alTocarActualizar: () {},
    )));
    await esperarTexto(tester, 'solo 6,6 MB');
    expect(find.textContaining('solo 6,6 MB'), findsOneWidget);
    await tester.pumpWidget(_envolver(BandaActualizacionGestion(
      veredicto: _veredicto,
      oferta: ofertaC(),
      alTocarActualizar: () {},
    )));
    await tester.pump();
    // Primer pintado tras el cambio: jamás «solo 3,0 MB»
    // (la ligera de C no está evaluada y no lo es).
    expect(find.textContaining('solo 3,0 MB'), findsNothing);
    expect(find.textContaining('solo 6,6 MB'), findsNothing);
    // Y al aterrizar la evaluación (false), el tamaño
    // completo, nunca el ligero.
    await esperarTexto(tester, '130,0 MB');
    expect(find.textContaining('solo 3,0 MB'), findsNothing);
  });
}
