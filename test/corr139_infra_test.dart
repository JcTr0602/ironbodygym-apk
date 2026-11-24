/// Carril corr139-infra — correcciones adjudicadas de la
/// oleada Gestión 1.39 (G12 fotos + G14 infraestructura).
/// Ítems: Nº59 G12-02, Nº60 G12-05, Nº61 G12-03, Nº95 G14-01,
/// Nº96 G14-02, Nº97 G14-03, Nº98 G14-06, Nº99 G14-07.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos.dart';
import 'package:ironbody_gym/theme.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

String _src(String p) => File(p).readAsStringSync();

String nombreVigente(String storagePath) {
  final san = storagePath.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
  final p = storagePath.toLowerCase();
  final ext = p.endsWith('.webp')
      ? '.webp'
      : p.endsWith('.png')
          ? '.png'
          : '.jpg';
  return '$san$ext';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final docs = Directory(
      '${Directory.current.path}/.tmp-corr139-infra/documents');
  final cacheDir = Directory('${docs.path}/fotos_cache');

  setUpAll(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
    await cacheDir.create(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return docs.path;
        }
        if (call.method == 'getTemporaryDirectory') return docs.path;
        return null;
      },
    );
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  Future<File> sembrar(String storagePath) async {
    final f = File('${cacheDir.path}/${nombreVigente(storagePath)}');
    await f.writeAsBytes(List<int>.filled(1024, 7), flush: true);
    return f;
  }

  group('Nº59 G12-02 · generación por ruta en FotoCache', () {
    test('invalidar sube la generación de la ruta y solo la suya',
        () async {
      const ruta = 'clientes/9101/uuid-g_display.webp';
      const otra = 'clientes/9101/uuid-h_display.webp';
      final g0 = FotoCache.instance.generacionDe(ruta);
      await FotoCache.instance.invalidar(ruta);
      expect(FotoCache.instance.generacionDe(ruta), g0 + 1,
          reason: 'una descarga en vuelo de esta ruta queda '
              'marcada como generación vieja');
      expect(FotoCache.instance.generacionDe(otra), 0,
          reason: 'las demás rutas no se tocan');
    });

    test('el descarte por generación vive antes del rename y '
        'la invalidación suelta la entrada en vuelo', () {
      final s = _src('lib/fotos.dart');
      final descarte = s.indexOf('_generacionDe(storagePath) != generacionSalida');
      final rename = s.indexOf('await tmp.rename(f.path)');
      expect(descarte, greaterThan(0));
      expect(rename, greaterThan(descarte),
          reason: 'el resultado viejo se descarta ANTES de '
              'aterrizar en disco');
      expect(s.contains('_enVuelo.remove(storagePath);'), isTrue,
          reason: 'invalidar suelta la descarga en vuelo');
      expect(s.contains('identical(_enVuelo[storagePath], fut)'),
          isTrue,
          reason: 'el futuro viejo no retira la entrada de '
              'una descarga nueva al completarse');
    });
  });

  group('Nº60 G12-05 · la caché de fotos se limpia al cerrar '
      'sesión', () {
    test('limpiarTodo borra disco y memoria', () async {
      const ruta = 'clientes/9102/uuid-i_display.webp';
      final sembrada = await sembrar(ruta);
      expect(await FotoCache.instance.enCache(ruta), isNotNull,
          reason: 'control: la foto está en caché');
      final g0 = FotoCache.instance.generacionDe(ruta);
      await FotoCache.instance.limpiarTodo();
      expect(await sembrada.exists(), isFalse,
          reason: 'el archivo sale del disco');
      expect(await FotoCache.instance.enCache(ruta), isNull,
          reason: 'y del índice en memoria');
      expect(FotoCache.instance.generacionDe(ruta),
          greaterThan(g0),
          reason: 'una descarga en vuelo de la sesión '
              'anterior no puede aterrizar tras la limpieza');
    });

    test('signOut invoca la limpieza de la caché de fotos', () {
      final s = _src('lib/auth.dart');
      final cierre = s.substring(s.indexOf('Future<void> signOut()'));
      expect(cierre.contains('FotoCache.instance.limpiarTodo()'),
          isTrue,
          reason: 'la limpieza va en la cadena del cierre, '
              'con su red de error propia');
    });
  });

  group('Nº61 G12-03 · el renovador del lease va protegido', () {
    test('los DOS db.update/rawUpdate del Timer.periodic van '
        'en try/catch', () {
      final s = _src('lib/fotos_cola.dart');
      final ini = s.indexOf('Timer.periodic(const Duration(seconds: 30)');
      final fin = s.indexOf('});', s.indexOf('fotos_worker_lease', ini));
      final cuerpo = s.substring(ini, fin);
      expect(cuerpo.contains('try {'), isTrue);
      expect(
          RegExp(r'try \{[^}]*await db\.update\(',
                  dotAll: true)
              .hasMatch(cuerpo),
          isTrue,
          reason: 'la escritura de la fila (la que iba sin '
              'red) queda dentro del try');
      expect(cuerpo.contains('catch (_) {}'), isTrue);
    });
  });

  group('Nº95 G14-01 · duración nunca cero con Reducir '
      'movimiento', () {
    testWidgets('resuelta da el suelo de 1 ms, no cero',
        (tester) async {
      late Duration conBandera, sinBandera;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(builder: (ctx) {
          conBandera =
              AppMovimiento.resuelta(ctx, AppMovimiento.media);
          return const SizedBox();
        }),
      ));
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: false),
        child: Builder(builder: (ctx) {
          sinBandera =
              AppMovimiento.resuelta(ctx, AppMovimiento.media);
          return const SizedBox();
        }),
      ));
      expect(conBandera, const Duration(milliseconds: 1),
          reason: 'ANIM-C1: nunca cero; el suelo es 1 ms');
      expect(sinBandera, AppMovimiento.media);
    });

    test('ningún sitio nombrado anima con Duration.zero', () {
      for (final p in ['lib/ui/marco.dart', 'lib/ui/componentes.dart']) {
        final s = _src(p);
        expect(s.contains('? Duration.zero : AppMovimiento'), isFalse,
            reason: '$p conserva un ternario a cero');
        expect(s.contains('reducir ? Duration.zero'), isFalse,
            reason: '$p conserva un ternario a cero');
        expect(s.contains('reducido ? Duration.zero'), isFalse,
            reason: '$p conserva un ternario a cero');
      }
      final d = _src('lib/ui/diseno.dart');
      expect(
          d.contains(
              'disableAnimations ? Duration.zero : duracion'),
          isFalse,
          reason: 'el helper único tampoco resuelve a cero');
    });
  });

  group('Nº96 G14-02 · limpiarDigitosTelefono', () {
    test('un local de 8 que empieza por 53 con un dígito de '
        'más se trunca a SUS 8, no se amputa', () {
      expect(limpiarDigitosTelefono('531234567'), '53123456');
      expect(limpiarDigitosTelefono('53123456'), '53123456');
    });

    test('el internacional de 10 empezando en 53 sí pierde '
        'el prefijo', () {
      expect(limpiarDigitosTelefono('5353123456'), '53123456');
      expect(limpiarDigitosTelefono('+53 5819 1577'), '58191577');
    });

    test('los demás casos de siempre no cambian', () {
      expect(limpiarDigitosTelefono('58191577'), '58191577');
      expect(limpiarDigitosTelefono('581915779'), '58191577');
      expect(limpiarDigitosTelefono('58 19 15 77'), '58191577');
      expect(limpiarDigitosTelefono(''), '');
    });
  });

  group('Nº97 G14-03 · el aviso de sesión cerrada sobrevive '
      'al montaje del login', () {
    test('LoginScreen reacciona al aviso que llega tras '
        'montar (didUpdateWidget)', () {
      final s = _src('lib/ui/login.dart');
      expect(s.contains('void didUpdateWidget'), isTrue);
      final cuerpo = s.substring(s.indexOf('void didUpdateWidget'));
      expect(cuerpo.contains('widget.aviso'), isTrue);
      expect(cuerpo.contains('_errorEsAviso = true'), isTrue);
    });
  });

  group('Nº98 G14-06 · el arranque pinta el logo entero', () {
    test('MarcaArranque usa contain sobre fondo grafito, '
        'como el login (GC-13)', () {
      final s = _src('lib/ui/arranque_marca.dart');
      expect(s.contains('fit: BoxFit.contain'), isTrue);
      expect(s.contains('fit: BoxFit.cover'), isFalse,
          reason: 'cover recortaba el wordmark: «RON BODY '
              'GYM»');
      expect(s.contains('AppColores.grafitoTactico'), isTrue,
          reason: 'el hueco del contain va sobre el grafito '
              'del propio arte, como en el login');
    });
  });

  group('Nº99 G14-07 · cambiar el tema apaga el Modo Sol', () {
    test('setTema apaga el Modo Sol', () async {
      ThemeController.modoSol.value = true;
      addTearDown(() => ThemeController.modoSol.value = false);
      final s = _src('lib/theme.dart');
      final cuerpo =
          s.substring(s.indexOf('static Future<void> setTema'));
      expect(
          cuerpo.substring(0, cuerpo.indexOf('static Future<void> setFontScale'))
              .contains('setModoSol(false)'),
          isTrue,
          reason: 'la puerta del tema deja de ser muerta: '
              'cambiar el tema apaga el Sol');
    });
  });
}
