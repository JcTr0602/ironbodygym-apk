/// Cura de la foto de permisos (decisión de Jc, 2026-12-16):
/// la vigencia de la foto cacheada pasa de 72 h a 1 mes
/// (30 días) desde el último refresco bueno. El censo
/// offline total de la 1.51 cazó que con 72 h un entrenador
/// que pasara 3 días sin un refresco bueno llegaba al gym
/// sin poder cobrar, inscribir ni cerrar turno, aunque su
/// permiso en el servidor estuviera perfecto.
///
/// Bordes probados contra el comportamiento real (foto
/// sembrada en SharedPreferences + refresco que falla, como
/// en offline): dentro del mes pasa; pasado el mes, la foto
/// cae a fail-closed igual que antes; el dueño nunca vence
/// (guardas de isOwner, por inspección de fuente: montar su
/// sesión en test exigiría un servidor de auth).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Siembra la foto de un entrenador (sin sesión: usuario '')
/// cuyo último refresco bueno fue hace [antiguedad], y la
/// levanta con cargar() sin red (URL muerta: la RPC falla y
/// manda la foto de la caché, como en el gym).
Future<PermisosEntrenador> _levantarFoto(Duration antiguedad) async {
  final epochRefresco =
      ahoraHabana().subtract(antiguedad).millisecondsSinceEpoch ~/ 1000;
  SharedPreferences.setMockInitialValues({
    'cache_permisos_entrenador_json@': jsonEncode({
      'can_cobrar_pagos': true,
      'can_inscribir_clientes': true,
    }),
    'cache_entrenador_activo@': true,
    'cache_entrenador_habilitado@': true,
    'cache_permisos_refresco_epoch@': epochRefresco,
  });
  final p = PermisosEntrenador();
  p.limpiar();
  await p.cargar();
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'dummy',
    );
  });

  test('la constante es 1 mes (30 días), no 72 h', () {
    expect(PermisosEntrenador.kVigenciaFotoPermisos,
        const Duration(days: 30));
    final src = File('lib/permisos_entrenador.dart').readAsStringSync();
    expect(src.contains('Duration(hours: 72)'), isFalse);
  });

  test('refresco de hace 4 días: vigente (con 72 h ya caía)', () async {
    final p = await _levantarFoto(const Duration(days: 4));
    expect(p.cargado, isTrue);
    expect(p.fotoPermisosVencida, isFalse);
    expect(p.canCobrarPagos, isTrue);
    expect(p.canInscribirClientes, isTrue);
  });

  test('refresco de hace 29 días: vigente, pasa al instante', () async {
    final p = await _levantarFoto(const Duration(days: 29));
    expect(p.fotoPermisosVencida, isFalse);
    expect(p.canCobrarPagos, isTrue);
  });

  test('borde interior: 30 días menos 1 hora sigue vigente', () async {
    final p = await _levantarFoto(
        const Duration(days: 30) - const Duration(hours: 1));
    expect(p.fotoPermisosVencida, isFalse);
    expect(p.canCobrarPagos, isTrue);
  });

  test('borde exterior: 30 días más 1 hora cae a fail-closed', () async {
    final p = await _levantarFoto(
        const Duration(days: 30) + const Duration(hours: 1));
    expect(p.fotoPermisosVencida, isTrue);
    // La foto dice «sí» y aun así no pasa: vencida vale «no».
    expect(p.canCobrarPagos, isFalse);
    expect(p.canInscribirClientes, isFalse);
  });

  test('refresco de hace 60 días: vencida, fail-closed', () async {
    final p = await _levantarFoto(const Duration(days: 60));
    expect(p.fotoPermisosVencida, isTrue);
    expect(p.canCobrarPagos, isFalse);
  });

  test('el dueño nunca vence ni se le cierra el _check (diseño vigente)',
      () {
    final src = File('lib/permisos_entrenador.dart').readAsStringSync();
    // fotoPermisosVencida: el dueño sale antes de mirar la foto.
    final getter = src.substring(
        src.indexOf('bool get fotoPermisosVencida'),
        src.indexOf('bool _fotoVencidaSinDueno'));
    expect(getter.contains('if (AuthService().isOwner) return false;'),
        isTrue);
    // _check: el dueño pasa siempre, antes del fail-closed.
    final check = src.substring(src.indexOf('bool _check(String key)'),
        src.indexOf('bool get canGeneratePin'));
    expect(check.contains('if (AuthService().isOwner) return true;'),
        isTrue);
    expect(
        check.indexOf('if (AuthService().isOwner) return true;') <
            check.indexOf('if (_fotoVencidaSinDueno()) return false;'),
        isTrue);
  });
}
