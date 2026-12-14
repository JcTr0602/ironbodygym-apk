/// 1.50 (B10b-02, MATIZADA) — el ojo de la contraseña
/// del login lleva tooltip («Mostrar/Ocultar
/// contraseña») y suelo de 48 declarado, y el hueco
/// del sufijo del campo declara ese mismo suelo.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/login.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('B10b-02: el ojo se nombra y mide su suelo', (t) async {
    await t.runAsync(() async {
      try {
        await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
      } catch (_) {}
    });
    await t.pumpWidget(const MaterialApp(home: LoginScreen()));
    await t.pump();

    expect(find.byTooltip('Mostrar contraseña'), findsOneWidget);
    final ojo = find.widgetWithIcon(
        IconButton, Icons.visibility_rounded);
    expect(ojo, findsOneWidget);
    final boton = t.widget<IconButton>(ojo);
    expect(boton.constraints!.minWidth, 48);
    expect(boton.constraints!.minHeight, 48);
    expect(t.getSize(ojo).height, greaterThanOrEqualTo(48));

    // El campo declara el suelo de su hueco de sufijo.
    final campos = find.byType(TextField);
    final pass = t.widget<TextField>(campos.at(1));
    expect(pass.decoration!.suffixIconConstraints!.minWidth, 48);
    expect(pass.decoration!.suffixIconConstraints!.minHeight, 48);

    // Y el ojo sigue alternando, con su nombre al día.
    await t.tap(ojo);
    await t.pump();
    expect(find.byTooltip('Ocultar contraseña'), findsOneWidget);
  });
}
