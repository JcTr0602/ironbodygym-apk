/// Y2 · D-01 — el predicado único de detección del PIN v2
/// malformado y la decisión de Ajustes (¿se puede exigir el
/// PIN actual?).
///
/// Fixtures de guardados: v1 sano, v2 sano, v2 malformado
/// literal de la 1.35/1.36, v2 con la 3.ª parte corta y v2
/// con la 3.ª parte de 64 caracteres no hex. El predicado no
/// debe confundir JAMÁS un guardado sano con uno dañado:
/// un falso positivo dejaría a un usuario sano reparando un
/// PIN que funciona; un falso negativo deja al dañado
/// quemando intentos contra «PIN incorrecto».
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const sal = '0123456789abcdef0123456789abcdef';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      anonKey: 'test-anon-key',
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  test('D-01 · el predicado distingue cada forma de guardado',
      () async {
    final perfil = PerfilService.instance;
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    final v2Sano = await perfil.hashPinNuevo('1234');

    // Sanos: nunca malformados.
    expect(PerfilService.esPinGuardadoV2Malformado(v1), isFalse,
        reason: 'un v1 sano no es un v2 malformado');
    expect(PerfilService.esPinGuardadoV2Malformado(v2Sano), isFalse,
        reason: 'un v2 sano (3.ª parte hex de 64) no es malformado');
    expect(PerfilService.esPinGuardadoV2Malformado(null), isFalse,
        reason: 'sin PIN no hay daño que detectar');
    expect(PerfilService.esPinGuardadoV2Malformado(''), isFalse);
    expect(PerfilService.esPinGuardadoV2Malformado('xyz'), isFalse,
        reason: 'un valor sin prefijo v2 va por la vía v1, no '
            'por esta detección');

    // Dañados de campo y de laboratorio.
    expect(
        PerfilService.esPinGuardadoV2Malformado(
            r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}'),
        isTrue,
        reason: 'el literal sin interpolar de la 1.35/1.36');
    expect(
        PerfilService.esPinGuardadoV2Malformado('v2\$$sal\$abc123'),
        isTrue,
        reason: 'tercera parte corta');
    expect(
        PerfilService.esPinGuardadoV2Malformado(
            'v2\$$sal\$${'z' * 64}'),
        isTrue,
        reason: 'tercera parte de 64 caracteres pero no hex');
    expect(PerfilService.esPinGuardadoV2Malformado('v2\$$sal'), isTrue,
        reason: 'v2 sin tercera parte');
  });

  test('D-01 · la lectura del guardado vivo detecta el daño',
      () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(
        r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}');
    expect(await perfil.pinGuardadoDanado(), isTrue);
    await perfil.setPinHash(await perfil.hashPinNuevo('1234'));
    expect(await perfil.pinGuardadoDanado(), isFalse);
    await perfil.setPinHash(null);
    expect(await perfil.pinGuardadoDanado(), isFalse);
  });

  test('D-01 · Ajustes: exigir el PIN actual solo si puede '
      'verificar (con el dañado, la reparación va sin él)',
      () async {
    final perfil = PerfilService.instance;
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    final v2Sano = await perfil.hashPinNuevo('1234');

    expect(PerfilService.verificacionActualExigible(v2Sano), isTrue);
    expect(PerfilService.verificacionActualExigible(v1), isTrue,
        reason: 'un v1 sano sí puede verificar su PIN actual');
    expect(
        PerfilService.verificacionActualExigible(
            r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}'),
        isFalse,
        reason: 'exigir el actual al dañado es exigir lo imposible');
    expect(PerfilService.verificacionActualExigible(null), isFalse,
        reason: 'sin PIN no hay nada que verificar');
    expect(PerfilService.verificacionActualExigible(''), isFalse);
  });
}
