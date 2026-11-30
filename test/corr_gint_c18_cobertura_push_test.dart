/// CORR-GINT C-18 (G-INT-14, adjudicación del pase Neon
/// de integración de Gestión): la cobertura Dart que
/// faltaba del frente push/crash.
///
/// - CrashReport.reportar sanea también la PILA (no solo
///   el mensaje): la pila de un error de red trae la URL
///   con el teléfono/token y no debe cruzar en claro.
/// - PushRegistroStaff.registrarSesion fija el usuario
///   de Crashlytics con el installation_id (sin PII) —
///   verificado contra el canal ironbody_gym/crash.
/// - Los métodos de PushNativa aún sin cubrir
///   (instalacionId, permisoCanalStaff, gmsDisponible)
///   contra el canal ironbody_gym/push: parseo y
///   tolerancia a canal caído.
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/crash_report.dart';
import 'package:ironbody_gym/push_staff.dart';

const _canalPush = MethodChannel('ironbody_gym/push');
const _canalCrash = MethodChannel('ironbody_gym/crash');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CrashReport.reportar sanea mensaje Y pila', () {
    final llamadas = <MethodCall>[];

    setUp(() {
      llamadas.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, (call) async {
        llamadas.add(call);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, null);
    });

    test('la pila con un teléfono internacional sale '
        'enmascarada', () async {
      await CrashReport.reportar(
        'sync',
        Exception('fallo con 58191577'),
        StackTrace.fromString('#0  subir (https://x.cu/'
            'wa.me/5358191577?token=secreto123)\n'
            '#1  main'),
      );
      final c = llamadas.single;
      expect(c.method, 'registrarError');
      final args = c.arguments as Map;
      expect(args['mensaje'], contains('[telefono]'));
      expect(args['mensaje'], isNot(contains('58191577')));
      expect(args['pila'], contains('[telefono]'));
      expect(args['pila'], isNot(contains('5358191577')));
      expect(args['pila'], contains('token=[token]'));
      expect(args['pila'], isNot(contains('secreto123')));
    });
  });

  group('registrarSesion fija el usuario de Crashlytics',
      () {
    final llamadasCrash = <MethodCall>[];

    setUp(() {
      llamadasCrash.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, (call) async {
        llamadasCrash.add(call);
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalCrash, null);
    });

    test('fijarUsuario viaja con el installation_id '
        '(sin PII)', () async {
      final svc = PushRegistroStaff(
        rpc: (f, p) async => {'ok': true},
        identidad: () async =>
            (installationId: 'inst-c18', token: 'tok'),
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.registrarSesion(), isTrue);
      final fijar = llamadasCrash
          .where((c) => c.method == 'fijarUsuario')
          .toList();
      expect(fijar, hasLength(1));
      expect(fijar.single.arguments, {'id': 'inst-c18'});
    });
  });

  group('PushNativa · métodos restantes (canal)', () {
    Object? respuesta;
    Object? error;

    setUp(() {
      respuesta = null;
      error = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, (call) async {
        if (error != null) throw error!;
        return respuesta;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, null);
    });

    test('instalacionId devuelve el id; vacío o canal '
        'caído → null', () async {
      respuesta = 'inst-xyz';
      expect(await PushNativa.instalacionId(), 'inst-xyz');
      respuesta = '';
      expect(await PushNativa.instalacionId(), isNull);
      error = PlatformException(code: 'sin_nativo');
      expect(await PushNativa.instalacionId(), isNull);
    });

    test('permisoCanalStaff solo acepta bool; otro tipo o '
        'canal caído → null', () async {
      respuesta = true;
      expect(await PushNativa.permisoCanalStaff(), isTrue);
      respuesta = 'si';
      expect(await PushNativa.permisoCanalStaff(), isNull);
      error = PlatformException(code: 'sin_nativo');
      expect(await PushNativa.permisoCanalStaff(), isNull);
    });

    test('gmsDisponible solo true es true', () async {
      respuesta = true;
      expect(await PushNativa.gmsDisponible(), isTrue);
      respuesta = null;
      expect(await PushNativa.gmsDisponible(), isFalse);
      error = PlatformException(code: 'sin_nativo');
      expect(await PushNativa.gmsDisponible(), isFalse);
    });
  });
}
