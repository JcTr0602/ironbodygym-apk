/// 1.38 · ARGON-137 (seguridad) — A4 y B8.
///
/// A4 (ALTA): con PinLockScreen EN PANTALLA, un `paused`
/// (salir a Home, matar desde recientes) sellaba la
/// actividad «ahora»; la reapertura en frío dentro de la
/// ventana veía transcurrido ≈ 0 y abría la principal SIN
/// PIN. La decisión pura `debeSellarActividad` no sella
/// con el PIN en pantalla.
///
/// B8 (BAJA): `ventanaSegura` era un interruptor sin
/// contador: PinLockScreen y el modal del PIN del cliente
/// podían solaparse y el dispose de uno apagaba
/// FLAG_SECURE con el otro aún visible. Ahora el canal
/// nativo solo se toca en las transiciones 0→1 y 1→0.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/home.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ARGON-137 A4 · debeSellarActividad', () {
    test('paused sin PIN en pantalla sella (comportamiento 137-01)', () {
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: false),
          isTrue);
    });

    test('paused CON el PIN en pantalla NO sella', () {
      expect(
          debeSellarActividad(AppLifecycleState.paused,
              pinEnPantalla: true),
          isFalse,
          reason: 'A4: sellar con el bloqueo visible dejaba '
              'la reapertura en frío sin PIN');
    });

    test('ningún otro estado sella, con o sin PIN', () {
      for (final estado in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.detached,
        AppLifecycleState.hidden,
      ]) {
        expect(debeSellarActividad(estado, pinEnPantalla: false),
            isFalse,
            reason: '$estado no sella');
        expect(debeSellarActividad(estado, pinEnPantalla: true),
            isFalse,
            reason: '$estado no sella');
      }
    });
  });

  group('ARGON-137 B8 · ventanaSegura con contador', () {
    const canal = MethodChannel('ironbody/seguridad');
    final llamadas = <String>[];

    setUp(() {
      llamadas.clear();
      PerfilService.reiniciarVentanaSeguraParaTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, (call) async {
        llamadas.add(call.method);
        if (call.method == 'elapsedRealtime') return 0;
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(canal, null);
      PerfilService.reiniciarVentanaSeguraParaTest();
    });

    test(
        'dos superficies solapadas: el primer dispose NO apaga '
        'la ventana segura', () async {
      await PerfilService.ventanaSegura(true); // PinLockScreen
      await PerfilService.ventanaSegura(true); // modal del PIN
      expect(llamadas, ['activarSeguro'],
          reason: 'el canal se activa una sola vez (0→1)');

      await PerfilService.ventanaSegura(false); // sale el bloqueo
      expect(llamadas, ['activarSeguro'],
          reason: 'B8: con el modal aún visible, FLAG_SECURE '
              'sigue puesto');

      await PerfilService.ventanaSegura(false); // sale el modal
      expect(llamadas, ['activarSeguro', 'desactivarSeguro'],
          reason: 'la última referencia sí desactiva (1→0)');
    });

    test('desactivar sin referencias es un no-op seguro', () async {
      await PerfilService.ventanaSegura(false);
      await PerfilService.ventanaSegura(false);
      expect(llamadas, isEmpty);
      expect(PerfilService.ventanaSeguraRefsParaTest, 0);
      await PerfilService.ventanaSegura(true);
      await PerfilService.ventanaSegura(false);
      expect(llamadas, ['activarSeguro', 'desactivarSeguro']);
    });
  });
}
