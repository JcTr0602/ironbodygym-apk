/// CORR-GINT A-7 (G-INT-08, adjudicación del pase Neon de
/// integración de Gestión): la marca de vista del push
/// guarda la revisión vista y el gobierno nativo queda
/// cableado al cierre de sesión.
///
/// - marcarPushVistaDeEntidad viaja CON la revisión por
///   el canal (sin ella el nativo no puede distinguir una
///   revisión nueva de la ya enseñada).
/// - pushEntregadoDeEntidad y resetearGobierno tienen
///   wrapper Dart (el canal ya los exponía y nadie los
///   llamaba: el logout no reseteaba el gobierno).
/// - Los wrappers sin consumidor (pushYaEntregado,
///   fijarSuenaFamilia, rutaNotificacionPendiente) se
///   retiran de PushNativa — contrato de fuente.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/push_staff.dart';

const _canalPush = MethodChannel('ironbody_gym/push');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PushNativa · marca de vista y gobierno (canal)', () {
    final llamadas = <MethodCall>[];

    setUp(() {
      llamadas.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, (call) async {
        llamadas.add(call);
        if (call.method == 'pushEntregadoDeEntidad') return true;
        return true;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_canalPush, null);
    });

    test('marcarPushVistaDeEntidad envía tipo, id y la '
        'revisión vista', () async {
      await PushNativa.marcarPushVistaDeEntidad('aviso', '12',
          revision: '3');
      final c = llamadas.single;
      expect(c.method, 'marcarPushVista');
      expect(c.arguments, {'tipo': 'aviso', 'id': '12', 'revision': '3'});
    });

    test('pushEntregadoDeEntidad consulta por la entidad',
        () async {
      expect(
          await PushNativa.pushEntregadoDeEntidad('aviso', '12'),
          isTrue);
      final c = llamadas.single;
      expect(c.method, 'pushEntregadoDeEntidad');
      expect(c.arguments, {'tipo': 'aviso', 'id': '12'});
    });

    test('resetearGobierno llega al canal', () async {
      await PushNativa.resetearGobierno();
      expect(llamadas.single.method, 'resetearGobierno');
    });
  });

  test('contrato de fuente: los wrappers huérfanos se '
      'retiraron y el logout resetea el gobierno', () {
    final push = File('lib/push_staff.dart').readAsStringSync();
    expect(push.contains('pushYaEntregado('), isFalse);
    expect(push.contains('fijarSuenaFamilia('), isFalse);
    // 1.45 (Avisos entre apps, P-4): rutaNotificacionPendiente
    // REVIVE con consumidor real (main.dart lo lee al arrancar
    // y al volver a primer plano para navegar a Actividad con
    // el filtro del autor). Ya no es huérfano: el contrato
    // pasa a exigir su presencia Y su consumo, no su ausencia.
    expect(push.contains('rutaNotificacionPendiente('), isTrue);
    expect(
        File('lib/main.dart')
            .readAsStringSync()
            .contains('PushNativa.rutaNotificacionPendiente()'),
        isTrue,
        reason: 'el wrapper revivido debe tener su consumidor '
            'en main.dart');
    final main = File('lib/main.dart').readAsStringSync();
    final i = main.indexOf('AuthService.alCerrarSesion');
    expect(i, isNonNegative);
    final gancho = main.substring(i, i + 900);
    expect(gancho.contains('PushNativa.resetearGobierno()'), isTrue,
        reason: 'el reset va dentro del gancho de cierre, '
            'tras la desvinculación');
  });
}
