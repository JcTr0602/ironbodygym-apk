// Cura offline de acceso (post-1.51) — arranque en frío:
// la foto persistida se restaura con las ops de acceso aún
// en cola ENCIMA (overlay en orden) y con la marca de
// pendiente que el reflejo local persistió. Archivo propio:
// el caché es un singleton y el arranque en frío exige
// partir de memoria vacía sin pasar por limpiar() (que por
// diseño borra la foto persistida al cerrar sesión).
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
  test('arranque en frío sin red: la foto persistida se pinta '
      'con las ops en cola encima, en orden', () async {
    await _abrirDbVacia();
    // La foto verificada de la sesión anterior…
    await LocalDb.instance.setMeta(
      'acceso_app_cache_v1',
      jsonEncode({
        'verificado_en': '2026-12-16T10:00:00-05:00',
        'filas': [filaBase()],
      }),
    );
    // …y dos ops encoladas sin subir (bloquear y desbloquear).
    await LocalDb.instance.queueOp(
        opUuid: 'fria-1',
        tipo: 'acceso_bloquear',
        payload: {'cliente_id': 7, 'hasta': null, 'motivo': 'X'});
    await LocalDb.instance.queueOp(
        opUuid: 'fria-2',
        tipo: 'acceso_desbloquear',
        payload: {'cliente_id': 7});
    await AccesoAppCache.instance.restaurarPersistidoSiFalta();
    final foto = AccesoAppCache.instance.obtener(7)!;
    expect(foto.estado, 'activo',
        reason: 'el overlay aplica las ops EN ORDEN: la última '
            'decisión manda');
    expect(foto.pendienteSync, isTrue);
  });

  test('la foto persistida con el reflejo ya aplicado se '
      'restaura con su marca', () async {
    await _abrirDbVacia();
    // Vaciar la memoria sin borrar la meta que se siembra
    // después: limpiar() borra la foto persistida (diseño de
    // cierre de sesión); se espera a que el borrado aterrice
    // y RECIÉN entonces se siembra la foto del «arranque».
    AccesoAppCache.instance.limpiar();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final fila = filaBase()
      ..['bloqueado'] = true
      ..['bloqueo_manual_vigente'] = true
      ..['pendiente_sync'] = true;
    await LocalDb.instance.setMeta(
      'acceso_app_cache_v1',
      jsonEncode({
        'verificado_en': '2026-12-16T10:00:00-05:00',
        'filas': [fila],
      }),
    );
    await AccesoAppCache.instance.restaurarPersistidoSiFalta();
    final foto = AccesoAppCache.instance.obtener(7)!;
    expect(foto.estado, 'bloqueado');
    expect(foto.pendienteSync, isTrue);
  });
}
