/// 1.37 · Frente de seguridad — hash del PIN.
///
/// 137-03 (G06-30, ADJ-18): un PIN guardado con el hash
/// viejo (v1: SHA-256 con la sal por defecto) se quedaba
/// así para siempre, aunque la app ya sabía crear el
/// formato fuerte (v2: sal aleatoria propia + 10 000
/// vueltas). Fijado aquí: al acertar — único momento con
/// el PIN en claro — el guardado migra a v2 y sigue
/// verificando; un v2 NO se re-hashea (idempotente); un
/// PIN erróneo no verifica ni migra nada.
///
/// Patrón del repo (perfil_seguridad_test): tests planos
/// con SharedPreferences sembrado y Supabase inicializado
/// contra un puerto muerto — sin cáscara.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  test('137-03 · un hash v1 verifica y migra a v2 al acertar',
      () async {
    final perfil = PerfilService.instance;
    // El formato viejo exacto: SHA-256 de
    // «ironbody-pin-<PIN>», sin prefijo v2$.
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    await perfil.setPinHash(v1);

    expect(await perfil.verificarPin('1234'), isTrue,
        reason: 'el PIN correcto verifica contra el hash v1');

    final migrado = await perfil.getPinHash();
    expect(migrado, isNotNull);
    expect(migrado!.startsWith('v2\$'), isTrue,
        reason: 'al acertar, el guardado migra a v2');
    expect(migrado, isNot(v1));

    // Y la sesión siguiente entra con el mismo PIN
    // contra el hash ya migrado.
    expect(await perfil.verificarPin('1234'), isTrue,
        reason: 'el hash migrado sigue verificando el PIN');
  });

  test('137-03 · un PIN erróneo no verifica ni migra', () async {
    final perfil = PerfilService.instance;
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    await perfil.setPinHash(v1);

    expect(await perfil.verificarPin('9999'), isFalse);
    expect(await perfil.getPinHash(), v1,
        reason: 'sin acierto no hay migración');
  });

  test('137-03 · hashPinNuevo produce un v2 que verifica '
      '(regresión: el resumen no se interpolaba)', () async {
    final perfil = PerfilService.instance;
    final v2 = await perfil.hashPinNuevo('1234');
    expect(v2.startsWith('v2\$'), isTrue);
    expect(v2.split('\$'), hasLength(3),
        reason: 'formato v2 de tres partes separadas');
    expect(v2.split('\$')[2], matches(RegExp(r'^[0-9a-f]{64}$')),
        reason: 'la tercera parte es el resumen SHA-256 '
            'real, no texto sin interpolar');
    await perfil.setPinHash(v2);
    expect(await perfil.verificarPin('1234'), isTrue);
  });

  test('137-03 · un hash v2 no se re-hashea al acertar', () async {
    final perfil = PerfilService.instance;
    final v2 = await perfil.hashPinNuevo('1234');
    await perfil.setPinHash(v2);

    expect(await perfil.verificarPin('1234'), isTrue);
    expect(await perfil.getPinHash(), v2,
        reason: 'el v2 queda byte a byte igual (sin '
            're-hash innecesario en cada entrada)');
  });
}
