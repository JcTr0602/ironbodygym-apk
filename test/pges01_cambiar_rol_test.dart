/// P-GES-01 (1.48): cambiar el rol de un usuario APK ENCOLA
/// la op `admin_usuario`.
///
/// El defecto: _cambiarRolFlujo corría dentro de
/// _conGuardaUsuarios y llamaba a _accion, que se envolvía en
/// la MISMA guarda y retornaba en silencio (_actuando ya era
/// true): no se encolaba nada y degradar a un admin no surtía
/// efecto. La guarda vive ahora en un solo nivel (los puntos
/// de entrada) y el encolado pasa por la costura única
/// encolarAdminUsuario, que es la que este test ejerce contra
/// la cola real de LocalDb.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/usuarios.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _abrirDbVacia() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  try {
    await File(dbPath).delete();
  } catch (_) {}
  await LocalDb.resetParaTest();
  await LocalDb.instance.db;
}

Future<List<Map<String, dynamic>>> _opsAdmin() async {
  final ops = await LocalDb.instance.pendingOps();
  return [
    for (final o in ops)
      if (o['tipo'] == 'admin_usuario') o,
  ];
}

void main() {
  test('cambiar rol encola la op admin_usuario con el rol nuevo',
      () async {
    await _abrirDbVacia();
    await encolarAdminUsuario(
        accion: 'cambiar_rol', username: 'gabriel', rol: 'admin');
    final ops = await _opsAdmin();
    expect(ops, hasLength(1));
    final payload = jsonDecode('${ops.single['payload']}') as Map;
    expect(payload['accion'], 'cambiar_rol');
    expect(payload['username'], 'gabriel');
    expect(payload['rol'], 'admin');
  });

  test('degradar a un admin también encola (rol entrenador)',
      () async {
    await _abrirDbVacia();
    await encolarAdminUsuario(
        accion: 'cambiar_rol', username: 'duany', rol: 'entrenador');
    final ops = await _opsAdmin();
    expect(ops, hasLength(1));
    final payload = jsonDecode('${ops.single['payload']}') as Map;
    expect(payload['accion'], 'cambiar_rol');
    expect(payload['rol'], 'entrenador');
  });

  test('payloadAdminUsuario: sin rol ni password no viajan claves',
      () {
    final p1 = payloadAdminUsuario(accion: 'bloquear', username: 'x');
    expect(p1, {'accion': 'bloquear', 'username': 'x'});
    final p2 = payloadAdminUsuario(
        accion: 'reset_pass', username: 'x', password: 'secreto1');
    expect(p2['password'], 'secreto1');
    expect(p2.containsKey('rol'), isFalse);
  });

  group('autoprotección en la capa de acción', () {
    test('el dueño no se bloquea, elimina, degrada ni se cierra',
        () {
      for (final accion in [
        'bloquear',
        'eliminar',
        'cambiar_rol',
        'forzar_cierre'
      ]) {
        expect(
            accionAdminUsuarioAutoprotegida(
                accion: accion,
                objetivo: ' JcTr0602 ',
                usuarioActual: 'jctr0602'),
            isTrue,
            reason: accion);
      }
    });

    test('sobre otro usuario no protege; desbloquear/reset sí pasan',
        () {
      expect(
          accionAdminUsuarioAutoprotegida(
              accion: 'bloquear',
              objetivo: 'gabriel',
              usuarioActual: 'jctr0602'),
          isFalse);
      expect(
          accionAdminUsuarioAutoprotegida(
              accion: 'desbloquear',
              objetivo: 'jctr0602',
              usuarioActual: 'jctr0602'),
          isFalse);
      expect(
          accionAdminUsuarioAutoprotegida(
              accion: 'reset_pass',
              objetivo: 'jctr0602',
              usuarioActual: 'jctr0602'),
          isFalse);
    });
  });
}
