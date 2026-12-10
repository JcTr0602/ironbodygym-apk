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

    // YUNQUE 1.42 (D-01): la ventana que el test de arriba
    // no cubría — el teléfono SÍ tiene ajustes (con la
    // tarifa vieja) y la edición local aún no completó la
    // vuelta servidor→ajustes→pull. El write-through no
    // puede pisar la edición ni la lectura devolver el
    // valor viejo: si en esa ventana se liquida un mes, la
    // foto congelaría la tarifa vieja (el daño de
    // diciembre, al revés).
    test(
        'Y-1.42/D-01: con ajustes aún en 250, una edición '
        'local del dueño a 300 NO se pisa ni se tapa',
        () async {
      await LocalDb.instance
          .setAjustes({'pago_entrenador_por_cliente': 250.0});
      // La edición real del dueño (escribe config con su
      // autoría y encola la op que aún no viajó).
      await PerfilService.instance.setPagoEntrenador(300);

      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 300,
          reason: 'la edición local no viajada es más nueva '
              'que los ajustes: manda ella');
      expect(
          await LocalDb.instance
              .getConfigNegocio('pago_entrenador_por_cliente'),
          '300',
          reason: 'el write-through no sobrescribió la '
              'edición pendiente');
    });

    test(
        'sin ajustes sincronizados, manda la config local '
        '(edición aún no viajada no se pierde)', () async {
      await LocalDb.instance.setConfigNegocio(
          'pago_entrenador_por_cliente', '300', 'test');

      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 300);
    });

    test('F1F-16: sin ajustes ni config NO hay tarifa (0), '
        'jamás el 150 sembrado', () async {
      // BD recién nacida: la semilla de onCreate (150, sin
      // autoría) NO es una tarifa confirmada — 1.48 F1F-16
      // deroga el respaldo histórico de 150.
      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 0);
    });

    // Panel Neon 1.42 (P3-H11): el test de arriba no aísla
    // el camino «sin fila» — la BD recién nacida trae la
    // semilla de onCreate en 150 y el test leía la semilla,
    // no el default. Aquí la fila se BORRA de verdad.
    test('P3-H11/F1F-16: sin la fila en config_negocio '
        '(borrada), no hay tarifa confirmada (0)',
        () async {
      final db = await LocalDb.instance.db;
      await db.delete('config_negocio',
          where: 'clave = ?',
          whereArgs: ['pago_entrenador_por_cliente']);
      expect(
          await LocalDb.instance
              .getConfigNegocio('pago_entrenador_por_cliente'),
          isNull,
          reason: 'la fila no existe: el camino sin fila '
              'queda aislado de la semilla');

      final pago = await PerfilService.instance.getPagoEntrenador();

      expect(pago, 0,
          reason: 'sin ajustes, sin config y sin caché '
              'confirmada: tarifa sin confirmar (F1F-16)');
    });

    // Panel Neon 1.42 (P3-H11): un ajuste inválido (0,
    // negativo, null, texto) NO se escribe a la config por
    // el write-through ni tapa el respaldo válido.
    test('P3-H11: ajustes inválidos no corrompen el '
        'write-through ni la config', () async {
      for (final invalido in <dynamic>[0, -50, null, 'abc']) {
        await LocalDb.instance
            .setAjustes({'pago_entrenador_por_cliente': invalido});

        final pago = await PerfilService.instance.getPagoEntrenador();

        expect(pago, 0,
            reason: 'con el ajuste en «$invalido» no manda '
                'la semilla de config (sin autoría): tarifa '
                'sin confirmar (F1F-16), nunca el inválido');
        expect(
            await LocalDb.instance
                .getConfigNegocio('pago_entrenador_por_cliente'),
            // INTEGRACIÓN 1.48: la semilla adjudicada es 250
            // desde F1B-12 (antes 150); el write-through sigue
            // sin escribir el inválido sobre la semilla.
            '250',
            reason: 'el write-through no escribió '
                '«$invalido» en la config local');
      }
    });
  });
}
