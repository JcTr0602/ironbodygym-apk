// Cura offline de acceso (post-1.51) — flujos del servicio:
// sin red (el push no confirma nada) cada acción se completa
// en local, la op queda 'pendiente' en ops_queue con su
// payload y la foto refleja la decisión marcada pendiente;
// con confirmación simulada queda aplicada; con rechazo
// simulado, el resultado trae el motivo en llano y el reflejo
// local se revierte (nada se pierde en silencio: la op queda
// además en la cola de incidencias del servidor).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/acceso_offline.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

Map<String, dynamic> filaBase() => {
      'cliente_id': 7,
      'nombre': 'Cliente Siete',
      'telefono': '51234567',
      'activo': true,
      'intentos_fallidos': 2,
      'bloqueado_hasta': null,
      'esta_bloqueado': false,
      'ultimo_acceso_en': null,
      'created_at': '2026-12-01T10:00:00-05:00',
      'debe_cambiar_pin': false,
      'forzar_cambio_pin': false,
      'bloqueado': false,
      'bloqueo_manual_vigente': false,
      'motivo_bloqueo': null,
      'revocado': false,
      'revocado_en': null,
      'total_accesos': 3,
      'ultimo_dispositivo': null,
      'ultima_app_version': null,
      'pin_cambiado_en': null,
      'ultimo_intento_fallido_en': null,
      'token_version': 1,
      'tiene_sesion': true,
      'creado_por': 'Jc',
    };

void _sembrarCache() {
  AccesoAppCache.instance.limpiar();
  AccesoAppCache.instance
      .aplicarCambioLocal(AccesoCliente.fromJson(filaBase()));
}

Future<void> _marcarPendientes(String estado, {String? error}) async {
  final db = await LocalDb.instance.db;
  await db.update(
    'ops_queue',
    {'estado': estado, if (error != null) 'error': error},
    where: "estado = 'pendiente' AND tipo LIKE 'acceso_%'",
  );
}

void main() {
  tearDown(() {
    AccesoOfflineService.pushParaTest = null;
  });

  test('sin red: bloquear se completa en local y queda '
      'pendiente en la cola', () async {
    await _abrirDbVacia();
    _sembrarCache();
    AccesoOfflineService.pushParaTest = () async {};
    final r = await AccesoOfflineService.instance.bloquear(7,
        hastaIso: '2027-01-15T05:00:00+00:00', motivo: 'Pago pendiente');
    expect(r.pendiente, isTrue);
    expect(r.rechazada, isFalse);
    final ops = await LocalDb.instance.pendingOps(tipos: kTiposOpsAcceso);
    expect(ops, hasLength(1));
    expect(ops.single['tipo'], 'acceso_bloquear');
    final payload =
        jsonDecode(ops.single['payload'] as String) as Map;
    expect(payload['cliente_id'], 7);
    expect(payload['motivo'], 'Pago pendiente');
    final foto = AccesoAppCache.instance.obtener(7)!;
    expect(foto.estado, 'bloqueado');
    expect(foto.pendienteSync, isTrue);
  });

  test('sin red: el reseteo de PIN entrega el PIN al momento '
      'y ese mismo PIN viaja en la op', () async {
    await _abrirDbVacia();
    _sembrarCache();
    AccesoOfflineService.pushParaTest = () async {};
    final r = await AccesoOfflineService.instance.resetearPin(7);
    expect(r.pendiente, isTrue);
    final pin = r.pinTemporal!;
    expect(pin, matches(RegExp(r'^\d{6}$')));
    expect(pin, isNot('123456'));
    final ops = await LocalDb.instance.pendingOps(tipos: kTiposOpsAcceso);
    expect(ops, hasLength(1));
    expect(ops.single['tipo'], 'acceso_resetear_pin');
    expect(
        (jsonDecode(ops.single['payload'] as String)
            as Map)['pin'],
        pin,
        reason: 'el PIN de la op es el entregado, no otro');
    final foto = AccesoAppCache.instance.obtener(7)!;
    expect(foto.debeCambiarPin, isTrue);
    expect(foto.pendienteSync, isTrue);
  });

  test('sin red: cambiar el teléfono se refleja y se encola',
      () async {
    await _abrirDbVacia();
    _sembrarCache();
    AccesoOfflineService.pushParaTest = () async {};
    final r = await AccesoOfflineService.instance
        .cambiarTelefono(7, '59876543');
    expect(r.pendiente, isTrue);
    expect(AccesoAppCache.instance.obtener(7)!.telefono, '59876543');
    final ops = await LocalDb.instance.pendingOps(tipos: kTiposOpsAcceso);
    expect(ops.single['tipo'], 'acceso_cambiar_telefono');
  });

  test('con confirmación del servidor: la acción queda '
      'aplicada', () async {
    await _abrirDbVacia();
    _sembrarCache();
    AccesoOfflineService.pushParaTest =
        () => _marcarPendientes('aplicada');
    final r = await AccesoOfflineService.instance.revocar(7);
    expect(r.aplicada, isTrue);
    final ops = await LocalDb.instance.pendingOps(tipos: kTiposOpsAcceso);
    expect(ops, isEmpty);
  });

  test('rechazo del servidor: motivo en llano y reflejo '
      'revertido (no hay pérdida silenciosa)', () async {
    await _abrirDbVacia();
    _sembrarCache();
    AccesoOfflineService.pushParaTest = () => _marcarPendientes(
        'rechazada',
        error: 'El cliente 7 no tiene acceso creado.');
    final r = await AccesoOfflineService.instance.bloquear(7);
    expect(r.rechazada, isTrue);
    expect(r.error, contains('no tiene acceso creado'));
    final foto = AccesoAppCache.instance.obtener(7)!;
    expect(foto.estado, 'activo',
        reason: 'el «no» del servidor deshace el reflejo local');
    expect(foto.pendienteSync, isFalse);
  });
}
