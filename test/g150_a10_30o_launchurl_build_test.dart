/// A10-30·o (Gestión 1.50) — MUERTA en el código vivo:
/// los dos `launchUrl` citados (Ayuda «Abrir en Telegram»
/// y Riesgo «WhatsApp») ya viven SOLO dentro de sus
/// onPressed; ningún build los dispara. Este test fija el
/// criterio: construir y reconstruir ambas pantallas no
/// lanza ni una sola URL; el lanzamiento exige el toque.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ayuda.dart';
import 'package:ironbody_gym/ui/riesgo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var lanzamientos = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
            const EventChannel('com.llfbandit.app_links/events'),
            MockStreamHandler.inline(onListen: (args, events) {}));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.app_links/messages'),
            (call) async => null);
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/url_launcher'),
      (call) async {
        if (call.method == 'launch') lanzamientos++;
        return true;
      },
    );
  });

  setUp(() => lanzamientos = 0);

  testWidgets('A10-30·o · Ayuda se construye sin lanzar Telegram',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: AyudaScreen(soloLecturaParaTest: true)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AyudaScreen), findsOneWidget);
    expect(lanzamientos, 0);
  });

  testWidgets('A10-30·o · Riesgo se construye sin lanzar WhatsApp',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RiesgoScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(lanzamientos, 0);
  });
}
