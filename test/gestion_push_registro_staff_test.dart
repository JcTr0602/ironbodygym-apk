// Frente push del staff (F4): el registro del token
// contra el contrato PREPARADO de servidor/09 — la RPC
// aún no está desplegada, así que el servicio tolera su
// ausencia (false, sin lanzar) y el contrato de
// parámetros queda fijado por este test.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/push_staff.dart';

const _canalPush = MethodChannel('ironbody_gym/push');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PushRegistroStaff.registrarSesion', () {
    test('envía el contrato exacto y confirma con ok:true', () async {
      String? funcion;
      Map<String, dynamic>? params;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          funcion = f;
          params = p;
          return {'ok': true};
        },
        identidad: () async =>
            (installationId: 'inst-1', token: 'tok-abc'),
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.registrarSesion(), isTrue);
      expect(funcion, 'registrar_token_push_staff');
      expect(params, {
        'p_installation_id': 'inst-1',
        'p_token': 'tok-abc',
        'p_plataforma': 'android',
        'p_permiso_canal_staff': true,
        'p_gms_disponible': true,
      });
    });

    test('sin GMS registra la instalación SIN token (el censo es el dato)',
        () async {
      Map<String, dynamic>? params;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          params = p;
          return {'ok': true};
        },
        identidad: () async => (installationId: 'inst-2', token: null),
        permiso: () async => null,
        gms: () async => false,
      );
      expect(await svc.registrarSesion(), isTrue);
      expect(params!['p_token'], isNull);
      expect(params!['p_gms_disponible'], isFalse);
      expect(params!['p_permiso_canal_staff'], isNull);
    });

    test('la RPC aún no desplegada devuelve false y no lanza', () async {
      final svc = PushRegistroStaff(
        rpc: (f, p) async =>
            throw Exception('PGRST202: function not found'),
        identidad: () async =>
            (installationId: 'inst-1', token: 'tok-abc'),
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.registrarSesion(), isFalse);
    });

    test('una respuesta sin ok:true no confirma', () async {
      final svc = PushRegistroStaff(
        rpc: (f, p) async => {'ok': false, 'error': 'SESION_INVALIDA'},
        identidad: () async =>
            (installationId: 'inst-1', token: 'tok-abc'),
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.registrarSesion(), isFalse);
    });

    test('sin identidad nativa no llama a la RPC', () async {
      var llamo = false;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          llamo = true;
          return {'ok': true};
        },
        identidad: () async => null,
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.registrarSesion(), isFalse);
      expect(llamo, isFalse);
    });
  });

  group('PushRegistroStaff.desvincularSesion', () {
    test('desvincula solo con el installation_id', () async {
      String? funcion;
      Map<String, dynamic>? params;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          funcion = f;
          params = p;
          return {'ok': true, 'desvinculado': true};
        },
        instalacion: () async => 'inst-1',
      );
      expect(await svc.desvincularSesion(), isTrue);
      expect(funcion, 'desvincular_token_push_staff');
      expect(params, {'p_installation_id': 'inst-1'});
    });

    test('su fallo nunca lanza (no puede bloquear el cierre)', () async {
      final svc = PushRegistroStaff(
        rpc: (f, p) async => throw Exception('red caída'),
        instalacion: () async => 'inst-1',
      );
      expect(await svc.desvincularSesion(), isFalse);
    });

    test('G-INT-06 · NO pide la identidad completa (que '
        'es la que paga la petición a FCM): solo la '
        'instalación', () async {
      var identidadPedida = false;
      final svc = PushRegistroStaff(
        rpc: (f, p) async => {'ok': true},
        identidad: () async {
          identidadPedida = true;
          return (installationId: 'inst-1', token: 'tok-abc');
        },
        instalacion: () async => 'inst-1',
      );
      expect(await svc.desvincularSesion(), isTrue);
      expect(identidadPedida, isFalse,
          reason: 'pedir la identidad sin token pendiente '
              'dispara FirebaseMessaging.getInstance().token: '
              'sin GMS puede no completar nunca y el cierre '
              'pagaba el timeout entero');
    });
  });

  group('G-INT-06 · ciclo de vida del token', () {
    test('con token guardado pero SIN GMS, p_token viaja '
        'null (no se reenvía un token muerto)', () async {
      Map<String, dynamic>? params;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          params = p;
          return {'ok': true};
        },
        identidad: () async =>
            (installationId: 'inst-gms', token: 'tok-viejo'),
        permiso: () async => true,
        gms: () async => false,
      );
      expect(await svc.registrarSesion(), isTrue);
      expect(params!['p_token'], isNull);
      expect(params!['p_gms_disponible'], isFalse);
    });

    test('el reintento al volver registra solo si el '
        'token vigente no consta registrado', () async {
      var llamadas = 0;
      var tokenActual = 'tok-1';
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          llamadas++;
          return {'ok': true};
        },
        identidad: () async =>
            (installationId: 'inst-re', token: tokenActual),
        permiso: () async => true,
        gms: () async => true,
      );
      // Primera vuelta: no consta → registra.
      expect(await svc.reintentarRegistroSiPendiente(), isTrue);
      expect(llamadas, 1);
      // Segunda vuelta con el mismo token: ya consta →
      // no toca la red.
      expect(await svc.reintentarRegistroSiPendiente(), isTrue);
      expect(llamadas, 1);
      // Rotación de FCM con la app viva: el token nuevo
      // no consta → se registra en la siguiente vuelta.
      tokenActual = 'tok-2';
      expect(await svc.reintentarRegistroSiPendiente(), isTrue);
      expect(llamadas, 2);
    });

    test('un registro fallido no consta: la siguiente '
        'vuelta vuelve a intentarlo', () async {
      var llamadas = 0;
      final svc = PushRegistroStaff(
        rpc: (f, p) async {
          llamadas++;
          if (llamadas == 1) throw Exception('sin red');
          return {'ok': true};
        },
        identidad: () async =>
            (installationId: 'inst-re2', token: 'tok-1'),
        permiso: () async => true,
        gms: () async => true,
      );
      expect(await svc.reintentarRegistroSiPendiente(), isFalse);
      expect(await svc.reintentarRegistroSiPendiente(), isTrue);
      expect(llamadas, 2);
    });
  });

  group('PushNativa.identidadPush (canal)', () {
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, null);
    });

    test('parsea el mapa del nativo; token vacío = sin token', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, (call) async {
        if (call.method == 'identidadPush') {
          return {'installationId': 'inst-9', 'token': ''};
        }
        return null;
      });
      final id = await PushNativa.identidadPush();
      expect(id, isNotNull);
      expect(id!.installationId, 'inst-9');
      expect(id.token, isNull);
    });

    test('sin nativo (canal caído) devuelve null', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, (call) async {
        throw PlatformException(code: 'sin_nativo');
      });
      expect(await PushNativa.identidadPush(), isNull);
    });
  });
}
