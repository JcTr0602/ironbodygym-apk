import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// E1-G3 (G11 del triaje de rojos): bootstrap global de la
/// suite. Sin este archivo, cada test que monta una
/// pantalla con AppLinks revienta con la
/// MissingPluginException de los canales de app_links —
/// y la excepción errante ROTABA entre archivos según la
/// carga (dis05, banco_widget, ui135_ui08, xmenores…):
/// el mismo rojo parecía de familias distintas.
///
/// El patrón es el que varios archivos ya aplicaban a
/// mano en su setUpAll (p. ej. ajustes_127_test): el
/// EventChannel de enlaces queda con un stream mudo y el
/// MethodChannel responde null (sin enlace inicial). Los
/// archivos que fijan su propio mock en setUpAll lo
/// sobrescriben sin conflicto.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockStreamHandler(
    const EventChannel('com.llfbandit.app_links/events'),
    MockStreamHandler.inline(onListen: (args, events) {}),
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.llfbandit.app_links/messages'),
    (call) async => null,
  );
  await testMain();
}
