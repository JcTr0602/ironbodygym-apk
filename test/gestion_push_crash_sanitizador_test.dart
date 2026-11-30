// Crashlytics (Gestión): el sanitizador es la ÚNICA
// puerta de los errores hacia Firebase — ningún
// teléfono, correo, JWT ni carnet puede cruzar el canal.
// Y el reporte por el canal viaja ya saneado.
// Espejo del test de Clientes (notif_firebase).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/crash_report.dart';

const _canalCrash = MethodChannel('ironbody_gym/crash');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sanitizador anti-PII', () {
    test('enmascara el teléfono cubano (5 + 7 dígitos)', () {
      expect(
          CrashReport.sanitizarParaCrash(
              'fallo al avisar al 58191577 por WhatsApp'),
          'fallo al avisar al [telefono] por WhatsApp');
    });

    test('enmascara el correo', () {
      expect(
          CrashReport.sanitizarParaCrash(
              'sesión de julio06021@gmail.com expirada'),
          'sesión de [correo] expirada');
    });

    test('enmascara el JWT completo', () {
      const jwt = 'eyJhbGciOiJIUzI1NiJ9'
          '.eyJzdWIiOiIxMjMifQ'
          '.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJVadQssw5c';
      final salida = CrashReport.sanitizarParaCrash('token $jwt roto');
      expect(salida, 'token [jwt] roto');
      expect(salida.contains('eyJ'), isFalse);
    });

    test('enmascara el carnet de 11 dígitos SIN comerse '
        'un teléfono dentro de la misma frase', () {
      final salida = CrashReport.sanitizarParaCrash(
          'carnet 95012012345 duplicado, tel 58191577');
      expect(salida, 'carnet [carnet] duplicado, tel [telefono]');
    });

    test('enmascara el Bearer', () {
      expect(
          CrashReport.sanitizarParaCrash(
              'Authorization: Bearer abc.def.ghi'),
          'Authorization: Bearer [token]');
    });

    test('el texto limpio pasa intacto', () {
      const limpio = 'Null check operator used on a null value';
      expect(CrashReport.sanitizarParaCrash(limpio), limpio);
    });

    group('G-INT-04 · las formas que se colaban', () {
      test('teléfono con prefijo 53 pegado (la forma wa.me '
          'que genera la propia app)', () {
        final s = CrashReport.sanitizarParaCrash(
            'abrir https://wa.me/5351234567?text=hola');
        expect(s, contains('[telefono]'));
        expect(s, isNot(contains('5351234567')));
      });

      test('teléfono con +53 y con espacios', () {
        expect(
            CrashReport.sanitizarParaCrash('llamar al +5351234567'),
            'llamar al [telefono]');
        expect(
            CrashReport.sanitizarParaCrash('llamar al 53 5123 4567'),
            'llamar al [telefono]');
      });

      test('móvil local que empieza por 6', () {
        expect(
            CrashReport.sanitizarParaCrash('avisar al 62345678'),
            'avisar al [telefono]');
      });

      test('un carnet que empieza por 53 se enmascara '
          'como carnet, no como teléfono a medias', () {
        expect(
            CrashReport.sanitizarParaCrash('carnet 53123456789'),
            'carnet [carnet]');
      });

      test('token opaco en parámetros de query', () {
        final s = CrashReport.sanitizarParaCrash(
            'GET https://x.co/rest?apikey=abc123XYZ&foo=1 falló; '
            'access_token=secretoOpaco; token=otroMas');
        expect(s, contains('apikey=[token]'));
        expect(s, contains('access_token=[token]'));
        expect(s, contains('token=[token]'));
        expect(s, contains('&foo=1'));
        expect(s, isNot(contains('abc123XYZ')));
        expect(s, isNot(contains('secretoOpaco')));
        expect(s, isNot(contains('otroMas')));
      });

      test('Bearer con alfabeto base64 completo (+, /, =): '
          'no queda cola en claro', () {
        final s = CrashReport.sanitizarParaCrash(
            'Authorization: Bearer abc+def/ghi== fin');
        expect(s, 'Authorization: Bearer [token] fin');
        expect(s, isNot(contains('def')));
      });
    });
  });

  group('reporte por el canal', () {
    test('el mensaje que cruza el canal va saneado',
        () async {
      Map<dynamic, dynamic>? enviado;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, (call) async {
        if (call.method == 'registrarError') {
          enviado = call.arguments as Map<dynamic, dynamic>;
        }
        return true;
      });
      await CrashReport.reportar(
        'framework',
        Exception('sin respuesta del 58191577'),
        StackTrace.fromString('#0  main (package:x/main.dart:1:1)'),
      );
      expect(enviado, isNotNull);
      expect(enviado!['mensaje'], contains('[telefono]'));
      expect(enviado!['mensaje'], isNot(contains('58191577')));
      expect(enviado!['origen'], 'framework');
    });

    test('un canal caído no rompe el reporte', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, (call) async {
        throw PlatformException(code: 'sin_nativo');
      });
      // No debe lanzar.
      await CrashReport.reportar(
          'plataforma', Exception('x'), null);
    });
  });
}
