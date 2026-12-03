/// YUNQUE 1.42 → 1.43 · D-03: `getPagoEntrenador` heredaba
/// el TTL de 60 s de la caché de ajustes: tras una sync que
/// trae la tarifa nueva, Nómina podía leer la vieja hasta
/// 60 s (la caché es por isolate: el ciclo de sync escribe
/// la BD sin invalidar la del isolate de UI).
///
/// Prueba de falsación del informe del carril D: fijar 250,
/// sellar la caché leyéndola, escribir 300 por BD directa
/// (la vía del isolate de sync: setMeta sin sellar la caché
/// de ESTE isolate) y releer antes de 60 s → debe dar 300.
///
/// La guarda Y-3 no se toca: con edición local del dueño
/// aún no viajada, manda la edición aunque la lectura sea
/// fresca.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  try {
    await File(p.join(dir, 'ironbody.db')).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('D-03 · la tarifa se lee fresca', () {
    setUp(() async {
      await _bdVacia();
    });

    test('tras la sync (BD directa a 300), getPagoEntrenador '
        'devuelve 300 sin esperar al TTL de 60 s', () async {
      await LocalDb.instance
          .setAjustes({'pago_entrenador_por_cliente': 250.0});
      // Primera lectura: sella la caché de ajustes de este
      // isolate con el 250.
      expect(await PerfilService.instance.getPagoEntrenador(), 250);

      // La sync asienta la tarifa nueva en la BD (otro
      // isolate: su setAjustes sella SU caché, no la de UI;
      // lo que cruza es la escritura en BD, aquí vía setMeta
      // directo, que no toca la caché local).
      await LocalDb.instance.setMeta('ajustes',
          jsonEncode({'pago_entrenador_por_cliente': 300.0}));

      // Releer «antes de 60 s»: con la caché heredada daría
      // 250; con la lectura fresca da el 300 de la BD.
      expect(await PerfilService.instance.getPagoEntrenador(), 300,
          reason: 'la tarifa de nómina no puede salir de una '
              'caché de ajustes de hasta 60 s');
    });

    test('la guarda Y-3 sigue mandando con lectura fresca: la '
        'edición local del dueño no viajada gana a los ajustes',
        () async {
      await LocalDb.instance
          .setAjustes({'pago_entrenador_por_cliente': 250.0});
      await PerfilService.instance.setPagoEntrenador(300);

      expect(await PerfilService.instance.getPagoEntrenador(), 300);
      expect(
          await LocalDb.instance
              .getConfigNegocio('pago_entrenador_por_cliente'),
          '300');
    });
  });
}
