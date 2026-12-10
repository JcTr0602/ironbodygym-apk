// 1.48 (F3S-02): la cabecera se separa por el borde de
// tarjeta que se intensifica un escalón con el scroll; la
// elevación queda fija en su mínimo (sustituye el salto
// 1→4 de SL-X2/G01-10).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<(double, Color)> _pintar(WidgetTester t,
    {required bool conScroll}) async {
  await t.pumpWidget(MaterialApp(
    theme: AppTema.oscuro(),
    home: Scaffold(
      body: Column(
        children: [
          CabeceraMarco(
            rol: 'Dueño',
            nombre: 'Julio César Pérez Ramírez',
            onSyncTap: () {},
            onLupa: () {},
            onAccionPerfil: (_) {},
            conScroll: conScroll,
          ),
        ],
      ),
    ),
  ));
  await t.pumpAndSettle();
  final m = t.widget<Material>(find
      .descendant(
          of: find.byType(CabeceraMarco), matching: find.byType(Material))
      .first);
  final caja = t.widget<DecoratedBox>(
      find.byKey(const ValueKey('cabecera-borde')));
  final deco = caja.decoration as BoxDecoration;
  return (m.elevation, (deco.border! as Border).bottom.color);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'x');
    } catch (_) {}
  });

  testWidgets('sin scroll: elevación mínima fija y borde de tarjeta base',
      (t) async {
    final (elev, color) = await _pintar(t, conScroll: false);
    expect(elev, 1);
    expect(color.a, closeTo(AppColores.bordeTarjetaOscuro.a, 0.001));
  });

  testWidgets('con scroll: la elevación NO salta; el borde sube un escalón',
      (t) async {
    final (elev, color) = await _pintar(t, conScroll: true);
    expect(elev, 1);
    expect(color.a, closeTo(AppOpacidad.bordeTinte, 0.001));
    expect(color.a, greaterThan(AppColores.bordeTarjetaOscuro.a));
  });
}
