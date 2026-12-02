/// 1.42 · Tarifa de nómina FUENTE ÚNICA (regresión del caso real
/// de diciembre de 2026): la app enseñaba «2 pagados × 150 CUP»
/// con la tarifa ya a 250 en el servidor.
///
/// Causa: `getPagoEntrenador` leía primero la tabla local
/// `config_negocio`, cuya fila nace SEMBRADA a '150' al crear la
/// BD y jamás se actualiza por sync; esa semilla tapaba los
/// ajustes sincronizados (la clave de meta del servidor, la
/// única fuente — la misma que lee el bot). El arreglo invierte
/// el orden: ajustes primero, con write-through que alinea la
/// config local; config_negocio y la caché quedan de respaldo.
///
/// Sin Supabase ni red: solo LocalDb (ffi) + SharedPreferences
/// mock, el arnés de lote135_sl9_panel_test.
library;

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

  group('getPagoEntrenador — fuente única (meta del servidor)', () {
    setUp(() async {
      await _bdVacia();
    });

    test(
        'la semilla local de 150 NO tapa los ajustes del servidor a 250 '
        '(el caso de diciembre de 2026)', () async {
      // El estado envenenado del teléfono real: config local en
      // 150 (la semilla) y ajustes ya sincronizados con el 250
      // que el servidor publica desde meta.
      await LocalDb.instance.setConfigNegocio(
          'pago_entrenador_por_cliente', '150', 'test');
      await LocalDb.instance
          .setAjustes({'pago_entrenador_por_cliente': 250.0});

      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 250,
          reason: 'la tarifa vigente es la de meta (250), no la '
              'semilla local (150)');
      // Write-through: la config local queda alineada y deja de
      // tapar la fuente en lecturas futuras.
      expect(
          await LocalDb.instance
              .getConfigNegocio('pago_entrenador_por_cliente'),
          '250',
          reason: 'la lectura alinea la config local con el '
              'servidor');
    });

    test(
        'sin ajustes sincronizados, manda la config local '
        '(edición aún no viajada no se pierde)', () async {
      await LocalDb.instance.setConfigNegocio(
          'pago_entrenador_por_cliente', '300', 'test');

      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 300);
    });

    test('sin ajustes ni config, el respaldo histórico es 150',
        () async {
      // BD recién nacida: si la semilla existe vale 150 y si no,
      // la caché vacía cae al default — en ambos caminos, 150.
      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 150);
    });
  });
}
