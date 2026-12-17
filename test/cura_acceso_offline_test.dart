// Cura offline de acceso (post-1.51) — piezas locales:
// el generador de PIN (algoritmo del servidor), el reflejo
// local de cada op sobre la foto de accesos y el overlay de
// ops pendientes al restaurar la foto persistida (arranque
// en frío sin red). Los flujos del servicio que encola viven
// en cura_acceso_offline_servicio_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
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

void main() {
  test('generarPinTemporalAcceso: siempre 6 dígitos, '
      '>=100000, nunca 123456 (algoritmo de la RPC viva)', () {
    for (var i = 0; i < 300; i++) {
      final pin = generarPinTemporalAcceso();
      expect(pin, matches(RegExp(r'^\d{6}$')));
      expect(int.parse(pin), greaterThanOrEqualTo(100000));
      expect(pin, isNot('123456'));
    }
  });

  test('accesoTrasOp refleja cada acción sobre la foto', () {
    final base = AccesoCliente.fromJson(filaBase());
    final bloqueado = accesoTrasOp(base, 'acceso_bloquear', {
      'cliente_id': 7,
      'hasta': '2027-01-15T05:00:00+00:00',
      'motivo': 'Pago pendiente',
    });
    expect(bloqueado.estado, 'bloqueado');
    expect(bloqueado.motivoBloqueo, 'Pago pendiente');
    expect(bloqueado.pendienteSync, isTrue);

    final desbloqueado =
        accesoTrasOp(bloqueado, 'acceso_desbloquear', {'cliente_id': 7});
    expect(desbloqueado.estado, 'activo');
    expect(desbloqueado.bloqueadoHasta, isNull);
    expect(desbloqueado.motivoBloqueo, isNull);

    final revocado =
        accesoTrasOp(base, 'acceso_revocar', {'cliente_id': 7});
    expect(revocado.estado, 'revocado');
    expect(revocado.tieneSesion, isFalse);

    final reactivado =
        accesoTrasOp(revocado, 'acceso_reactivar', {'cliente_id': 7});
    expect(reactivado.estado, 'activo');
    expect(reactivado.revocadoEn, isNull);

    final forzado = accesoTrasOp(
        base, 'acceso_forzar_cambio_pin', {'cliente_id': 7});
    expect(forzado.forzarCambioPin, isTrue);
    expect(forzado.pinPendiente, isTrue);

    final sinSesion =
        accesoTrasOp(base, 'acceso_cerrar_sesion', {'cliente_id': 7});
    expect(sinSesion.tieneSesion, isFalse);

    final telNuevo = accesoTrasOp(base, 'acceso_cambiar_telefono',
        {'cliente_id': 7, 'telefono': '59876543'});
    expect(telNuevo.telefono, '59876543');

    final pinReseteado = accesoTrasOp(base, 'acceso_resetear_pin',
        {'cliente_id': 7, 'pin': '482916'});
    expect(pinReseteado.debeCambiarPin, isTrue);
    expect(pinReseteado.intentosFallidos, 0);
    expect(pinReseteado.tieneSesion, isFalse);
    expect(pinReseteado.tokenVersion, base.tokenVersion + 1);
  });

  test('el reflejo local se PERSISTE en la foto guardada '
      '(la meta lleva el estado y la marca de pendiente)',
      () async {
    await _abrirDbVacia();
    AccesoAppCache.instance.limpiar();
    final reflejo = accesoTrasOp(AccesoCliente.fromJson(filaBase()),
        'acceso_bloquear', {'cliente_id': 7, 'hasta': null, 'motivo': 'X'});
    AccesoAppCache.instance.aplicarCambioLocal(reflejo);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final crudo = await LocalDb.instance.getMeta('acceso_app_cache_v1');
    expect(crudo, isNotNull);
    final j = jsonDecode(crudo!) as Map<String, dynamic>;
    final filas = j['filas'] as List;
    final fila = filas.single as Map<String, dynamic>;
    expect(fila['bloqueado'], isTrue);
    expect(fila['pendiente_sync'], isTrue,
        reason: 'toJson conserva la marca: al restaurar en frío '
            'la fila vuelve marcada (ver el test de arranque '
            'en frío en su propio archivo)');
    // Y la vuelta fromJson la lee tal cual.
    final vuelta = AccesoCliente.fromJson(fila);
    expect(vuelta.estado, 'bloqueado');
    expect(vuelta.pendienteSync, isTrue);
  });
}
