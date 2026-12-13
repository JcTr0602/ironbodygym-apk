/// 1.50 (B5b-16, MATIZADA) — sin preferencia guardada la
/// app nace en OSCURO (la casa es oscuro-primero), no en
/// «sistema»: abrir en claro en un teléfono en claro era
/// la mitad confirmada de la fila. La otra mitad (el
/// ciclo «miente» con el Sol encendido) ya la corrigió
/// A7f-13: ciclo() avanza desde el tema visible.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sin preferencia, el modo por defecto es oscuro', () async {
    SharedPreferences.setMockInitialValues({});
    await ThemeController.load();
    expect(ThemeController.mode.value, ThemeMode.dark);
    expect(await PerfilService.instance.getTema(), 'oscuro');
  });

  test('con preferencia guardada, load la respeta', () async {
    SharedPreferences.setMockInitialValues({'tema': 'claro'});
    await ThemeController.load();
    expect(ThemeController.mode.value, ThemeMode.light);
  });
}
