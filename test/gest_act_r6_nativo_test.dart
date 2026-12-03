// test/gest_act_r6_nativo_test.dart (Gestion)
// PORTE 1.43: espejo del de Clientes sobre el canal
// ironbody_gym/actualizador. El test del manifiesto
// de Clientes NO se porta aqui: el manifiesto y el
// FileProvider de Gestion son del carril nativo (N3/N5).
// ACTUALIZADOR R6 (diseño §5.7): el cliente Dart del
// puente `ironbody/actualizador` — parsea la identidad
// que lee Kotlin, degrada sin canal a los valores
// seguros y traduce el tipo de red a la sonda Wi-Fi.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/actualizador_nativo.dart';

const _canal = MethodChannel('ironbody_gym/actualizador');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mensajero =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    mensajero.setMockMethodCallHandler(_canal, null);
  });

  void mockear(Map<String, Object? Function(MethodCall)> respuestas) {
    mensajero.setMockMethodCallHandler(_canal, (call) async {
      final f = respuestas[call.method];
      if (f == null) throw MissingPluginException();
      return f(call);
    });
  }

  test('infoApk parsea paquete, versión y certificado de Kotlin',
      () async {
    mockear({
      'infoApk': (_) => {
            'paquete': 'com.ironbodygym.ironbody_clientes',
            'versionCode': 43,
            'certificadoSha256': 'abc123',
          },
    });
    final nativo = ActualizadorNativo(canal: _canal);
    final info = await nativo.infoApk('/x/descarga.apk');
    expect(info, isNotNull);
    expect(info!.paquete, 'com.ironbodygym.ironbody_clientes');
    expect(info.versionCode, 43);
    expect(info.certificadoSha256, 'abc123');
  });

  test('infoApk sin respuesta útil → null (APK ilegible)', () async {
    mockear({'infoApk': (_) => null});
    final nativo = ActualizadorNativo(canal: _canal);
    expect(await nativo.infoApk('/x/basura.apk'), isNull);
  });

  test('sin canal: puedeInstalar no bloquea y el resto degrada',
      () async {
    mensajero.setMockMethodCallHandler(_canal, null);
    final nativo = ActualizadorNativo(canal: _canal);
    expect(await nativo.puedeInstalarPaquetes(), isTrue);
    expect(await nativo.infoInstalada(), isNull);
    expect(await nativo.espacioLibreBytes('/x'), isNull);
    expect(await nativo.instalarApk('/x'), isFalse);
    expect(await nativo.tipoRed(), 'desconocida');
    expect(await nativo.sondaWifi(), isNull,
        reason: 'sin dato no se bloquea la descarga por ignorancia');
  });

  test('sondaWifi traduce el tipo de red grueso', () async {
    final nativo = ActualizadorNativo(canal: _canal);
    for (final (tipo, esperado) in [
      ('wifi', true),
      ('datos', false),
      ('otra', false),
      ('ninguna', false),
      ('desconocida', null),
    ]) {
      mockear({'tipoRed': (_) => tipo});
      expect(await nativo.sondaWifi(), esperado, reason: tipo);
    }
  });

  test('espacioLibreBytes e instalarApk pasan por el canal', () async {
    String? rutaInstalada;
    mockear({
      'espacioLibreBytes': (_) => 987654321,
      'instalarApk': (call) {
        rutaInstalada = (call.arguments as Map)['ruta']?.toString();
        return true;
      },
    });
    final nativo = ActualizadorNativo(canal: _canal);
    expect(await nativo.espacioLibreBytes('/x/descarga.apk'), 987654321);
    expect(await nativo.instalarApk('/x/descarga.apk'), isTrue);
    expect(rutaInstalada, '/x/descarga.apk');
  });

}
