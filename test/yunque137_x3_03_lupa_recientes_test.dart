/// Yunque Exhaustivo 1.37 · X3-03 (MEDIA): la lupa universal
/// excluye a los clientes protegidos de los RESULTADOS para
/// un no-dueño (`buscarClientesPanel`), pero en la base los
/// ofrecía en RECIENTES: la clave `lupa_recientes_v1` no se
/// liga a la sesión y un reciente guardado por el dueño se
/// pintaba en la sesión del entrenador del mismo teléfono.
///
/// Corrección: filtro de PINTURA con el mismo criterio que
/// los resultados (`esVistaProtegida`); el reciente NO se
/// borra del almacenamiento (sigue ahí para el dueño).
///
/// Sin sesión en el test, `AuthService().isOwner` es falso:
/// la pantalla se pinta como no-dueño.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/lupa_universal.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> _preparar(WidgetTester tester) async {
  const canalEventos = EventChannel('com.llfbandit.app_links/events');
  const canalMensajes = MethodChannel('com.llfbandit.app_links/messages');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
          canalEventos, MockStreamHandler.inline(onListen: (_, __) {}));
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(canalMensajes, (_) async => null);
  await tester.runAsync(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    // Los recientes llegan de la «sesión anterior» (la del
    // dueño): un protegido y un cliente normal.
    SharedPreferences.setMockInitialValues({
      'lupa_recientes_v1': ['cliente:88', 'cliente:89'],
    });
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
    } catch (_) {}
    final dir = await getDatabasesPath();
    try {
      await File(p.join(dir, 'ironbody.db')).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    await LocalDb.instance.upsertMirror('clientes', 88, {
      'id': 88,
      'nombre': 'Protegido Reciente',
      'telefono': '58190088',
      'pagado_hasta': '2027-01-01',
      'activo': 1,
      'protegido': 1,
    }, 1);
    await LocalDb.instance.upsertMirror('clientes', 89, {
      'id': 89,
      'nombre': 'Normal Reciente',
      'telefono': '58190089',
      'pagado_hasta': '2027-01-01',
      'activo': 1,
    }, 2);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'X3-03: como no-dueño, el reciente de un protegido NO se '
      'pinta; el de un cliente normal sí', (tester) async {
    await _preparar(tester);
    await tester
        .pumpWidget(const MaterialApp(home: LupaUniversalScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Normal Reciente'), findsOneWidget,
        reason: 'el reciente normal se sigue ofreciendo');
    expect(find.text('Protegido Reciente'), findsNothing,
        reason: 'el reciente protegido no se ofrece a un '
            'no-dueño, igual que en los resultados de búsqueda');

    // El filtro es de PINTURA: el reciente del protegido no
    // se borró del almacenamiento compartido (la sesión del
    // dueño lo sigue teniendo).
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('lupa_recientes_v1'),
        contains('cliente:88'),
        reason: 'filtrar al pintar no destruye el reciente '
            'del dueño');
  });
}
