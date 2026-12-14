/// 1.50 (B10b-05, CONFIRMADA) — cada dígito del PIN se
/// confirma con el tacto (antes solo vibraba el error
/// del PIN completo) y las teclas de dígito se anuncian
/// como botones con su cifra, como ya hacía Borrar.
///
/// Cáscara: la de los tests de PIN de la casa
/// (seguridad_137), más el canal de plataforma para
/// contar las vibraciones.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/pin_lock.dart';
import 'package:ironbody_gym/ui/primitivas.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final llamadas = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    llamadas.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/seguridad'), (call) async {
      if (call.method == 'elapsedRealtime') return 0;
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      llamadas.add(call.method);
      return null;
    });
    Tacto.fijarHabilitado(true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('ironbody/seguridad'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('B10b-05: teclear un dígito vibra ligero y se anuncia botón',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: const PinLockScreen(),
    ));
    await tester.pumpAndSettle();

    final cinco = find.text('5');
    expect(cinco, findsOneWidget);
    final nodo = tester.getSemantics(cinco);
    expect(nodo.flagsCollection.isButton, isTrue);

    await tester.tap(cinco);
    await tester.pump();
    expect(
        llamadas.where((m) => m.contains('HapticFeedback')).length, 1);
    expect(find.bySemanticsLabel('PIN: 1 de 4 dígitos'), findsOneWidget);

    // Borrar también confirma con el tacto.
    await tester.tap(find.byIcon(Icons.backspace_rounded));
    await tester.pump();
    expect(
        llamadas.where((m) => m.contains('HapticFeedback')).length, 2);
    expect(find.bySemanticsLabel('PIN: 0 de 4 dígitos'), findsOneWidget);
    handle.dispose();
  });
}
