/// Tests 1.39 (Argón GSYNC-PANTALLA GD-02) — pendientes
/// rutinarios fuera de la cola ya no pintan FALLO.
///
/// conteoTrabajoFueraCola sumaba en un solo total lo
/// accionable (revisión, rechazadas sin reconocer, todo
/// lo que está en error) y lo rutinario (fotos y
/// comprobantes simplemente pendientes). Salud devolvía
/// «fallo» y el Centro pintaba el icono rojo con ese
/// total: una foto esperando su turno era un fallo rojo
/// en dos pantallas mientras la Cola la pintaba ámbar.
///
/// La corrección descompone el conteo (fallos /
/// pendientesRutinarios) y separa el consumo: Salud solo
/// cae en «fallo» por los fallos (lo rutinario compone
/// «quedan cambios») y el Centro suma lo rutinario a la
/// voz de «por subir» y reserva el rojo y el «por
/// atender» — sin la jerga «fuera de la cola» — a los
/// fallos.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/salud_sync.dart';
import 'package:ironbody_gym/ui/centro_sync.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/salud_sync_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _bdVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_gd02.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

SaludSyncDatos _datos({
  int? pendientes = 0,
  int? fallidas = 0,
  int? trabajoFueraCola = 0,
  int? fallosFueraCola,
  int? pendientesRutinariosFueraCola,
}) {
  return SaludSyncDatos(
    tablas: const [],
    chequeoEn: null,
    completaEn: null,
    divergentes: 0,
    sinVerificar: const [],
    copiaUltima: null,
    copiaError: '',
    telefonos: const [],
    pendientes: pendientes,
    fallidas: fallidas,
    trabajoFueraCola: trabajoFueraCola,
    fallosFueraCola: fallosFueraCola,
    pendientesRutinariosFueraCola: pendientesRutinariosFueraCola,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  LocalDb.nombreArchivoDbForzado = 'test_gd02.db';

  tearDownAll(() {
    LocalDb.nombreArchivoDbForzado = null;
  });

  test('GD-02 (conteo): el total se descompone en fallos '
      'y pendientes rutinarios', () async {
    await _bdVacia();
    final db = await LocalDb.instance.db;
    // 1 op en revisión (fallo accionable).
    await db.insert('ops_queue', {
      'op_uuid': 'op-gd02-rev',
      'tipo': 'pago_mensual',
      'payload': jsonEncode({'cliente_id': 7}),
      'estado': 'necesita_revision',
      'creada_ts': '2026-11-20T09:38:00.000-04:00',
    });
    // 1 foto pendiente y 1 comprobante pendiente
    // (rutinarios: esperan su turno, no fallaron).
    await db.insert('fotos_cola', {
      'op_uuid': 'op-gd02-foto',
      'tipo': 'display',
      'cliente_id': 7,
      'ruta_local': '/tmp/gd02.webp',
      'estado': 'pendiente',
      'intentos': 0,
      'creado_en': '2026-11-20T09:38:00.000-04:00',
      'actualizado_en': '2026-11-20T09:38:00.000-04:00',
    });
    await db.insert('comprobantes_pago', {
      'comprobante_uuid': 'comp-gd02',
      'estado': 'pendiente',
      'creado_en': '2026-11-20T09:38:00.000-04:00',
    });

    final c = await LocalDb.instance.conteoTrabajoFueraCola();
    expect(c.total, 3);
    expect(c.fallos, 1,
        reason: 'solo la op en revisión es un fallo');
    expect(c.pendientesRutinarios, 2,
        reason: 'la foto y el comprobante pendientes son '
            'trabajo rutinario en espera');
  });

  test('GD-02 (Salud): lo rutinario compone «quedan '
      'cambios», no «fallo»; los fallos sí', () {
    expect(
        estadoSaludSync(
            pendientes: 0,
            fallidas: 0,
            hayTablasEnRojo: false,
            trabajoFueraCola: 2,
            fallosFueraCola: 0,
            pendientesRutinariosFueraCola: 2),
        EstadoSaludSync.quedanCambios,
        reason: 'con el total mezclado esto era «fallo»');
    expect(
        estadoSaludSync(
            pendientes: 0,
            fallidas: 0,
            hayTablasEnRojo: false,
            trabajoFueraCola: 3,
            fallosFueraCola: 1,
            pendientesRutinariosFueraCola: 2),
        EstadoSaludSync.fallo);
    // Compatibilidad: sin descomposición, el total
    // conserva su conducta histórica.
    expect(
        estadoSaludSync(
            pendientes: 0,
            fallidas: 0,
            hayTablasEnRojo: false,
            trabajoFueraCola: 2),
        EstadoSaludSync.fallo);
    // Y sin nada: todo subió.
    expect(
        estadoSaludSync(
            pendientes: 0,
            fallidas: 0,
            hayTablasEnRojo: false,
            trabajoFueraCola: 0,
            fallosFueraCola: 0,
            pendientesRutinariosFueraCola: 0),
        EstadoSaludSync.todoSubio);
  });

  test('GD-02 (aviso de Salud): el texto de fallo cuenta '
      'solo fallos y sin jerga; lo rutinario se nombra '
      'como espera', () {
    final avisoRutinario = avisoSaludSyncDe(_datos(
        trabajoFueraCola: 2,
        fallosFueraCola: 0,
        pendientesRutinariosFueraCola: 2));
    expect(avisoRutinario.tipo, TipoAviso.aviso);
    expect(avisoRutinario.texto, contains('Quedan cambios por subir'));
    expect(avisoRutinario.texto, contains('esperando'));

    final avisoFallo = avisoSaludSyncDe(_datos(
        trabajoFueraCola: 3,
        fallosFueraCola: 1,
        pendientesRutinariosFueraCola: 2));
    expect(avisoFallo.tipo, TipoAviso.error);
    expect(avisoFallo.texto, contains('quedan 1 elemento por atender'));
    expect(avisoFallo.texto, isNot(contains('fuera de la cola')));
  });

  test('GD-02 (Centro): lo rutinario suma a «por subir» '
      'y el «por atender» es solo de los fallos', () {
    expect(
        resumenMostradorSync(
            corriendo: false,
            pendientes: 0,
            enLinea: true,
            hayError: false,
            hayNovedades: false,
            fueraCola: 0,
            fueraColaRutinarios: 2),
        'Faltan 2 por subir');
    expect(
        resumenMostradorSync(
            corriendo: false,
            pendientes: 1,
            enLinea: true,
            hayError: false,
            hayNovedades: false,
            fueraCola: 0,
            fueraColaRutinarios: 1),
        'Faltan 2 por subir');
    expect(
        resumenMostradorSync(
            corriendo: false,
            pendientes: 0,
            enLinea: true,
            hayError: false,
            hayNovedades: false,
            fueraCola: 2),
        'Quedan 2 por atender');
  });
}
