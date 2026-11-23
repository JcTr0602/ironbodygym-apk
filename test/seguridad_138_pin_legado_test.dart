/// 1.38 — ARGON-138 P2-M1: la resurrección del PIN
/// malformado por la CLAVE LEGADA.
///
/// El guardado del PIN vive bajo dos claves posibles:
/// la nueva (_key, username limpio por usernameToEmail)
/// y la histórica (_keyLegado, username crudo en
/// minúsculas). Difieren cuando el username trae
/// mayúsculas, espacios o tildes — aquí la sesión es
/// «josé luis»: la clave nueva es
/// `seg_pin_hash_joseluis` y la legada
/// `seg_pin_hash_josé luis`.
///
/// El defecto: getPinHash migraba la legada a la nueva
/// SIN borrarla (copia, no mudanza) y setPinHash(null)
/// borraba solo la nueva. Con el daño viviendo en la
/// legada, la autocuración «curaba» la copia y la
/// siguiente lectura resucitaba el hash roto: la
/// curación dejaba de ser idempotente y el entrenador
/// quedaba atrapado otra vez.
///
/// Aquí: el daño solo en la legada se cura DE VERDAD
/// (no resucita, no se vuelve a curar ni a marcar), la
/// migración de un guardado sano es mudanza, y el
/// borrado a secas también alcanza las dos claves.
///
/// H-13b (Argón 1.38): la misma doctrina al FIJAR un
/// PIN nuevo — setPinHash con valor dejaba viva la
/// legada, y su hash viejo podía resucitar si la clave
/// nueva desaparecía por otra vía.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// El guardado roto exacto de la 1.35/1.36 (el mismo de
/// la batería de la autocuración).
const guardadoLiteralRoto =
    r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}';

/// Las dos claves del hash para la sesión «josé luis».
const claveNueva = 'seg_pin_hash_joseluis';
const claveLegada = 'seg_pin_hash_josé luis';

String _jwt(String email) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64({
    'sub': '00000000-0000-0000-0000-00000000d1',
    'aud': 'authenticated',
    'exp': 4102444800,
    'iat': 1700000000,
    'email': email,
    'role': 'authenticated',
    'app_metadata': {'telegram_id': 999001, 'provider': 'email'},
  });
  return '$header.$payload.firma-de-mentira';
}

Future<void> _fijarSesion() async {
  final sesion = jsonEncode({
    'access_token': _jwt('josé luis@ironbody.gym'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-de-mentira',
    'user': {
      'id': '00000000-0000-0000-0000-00000000d1',
      'aud': 'authenticated',
      'email': 'josé luis@ironbody.gym',
      'app_metadata': {'telegram_id': 999001, 'provider': 'email'},
      'user_metadata': <String, dynamic>{},
      'created_at': '2024-01-01T00:00:00.000Z',
    },
  });
  await Supabase.instance.client.auth.setInitialSession(sesion);
}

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
    await _fijarSesion();
  });

  test('P2-M1 · el daño solo en la legada se cura sin '
      'resucitar: ni se repite la curación ni la marca',
      () async {
    final perfil = PerfilService.instance;
    final p = await SharedPreferences.getInstance();
    // El daño vive SOLO en la clave legada (la nueva ni
    // existe): la migración por copia lo traía de vuelta
    // tras cada «curación».
    await p.setString(claveLegada, guardadoLiteralRoto);
    expect(p.getString(claveNueva), isNull);

    expect(await perfil.autocurarPinDanado(), isTrue,
        reason: 'había daño y se curó');
    expect(await perfil.getPinHash(), isNull,
        reason: 'la legada no resucita el hash roto en la '
            'siguiente lectura');
    expect(p.getString(claveLegada), isNull,
        reason: 'la legada quedó borrada, no solo tapada');
    expect(p.getString(claveNueva), isNull);
    expect(await perfil.pinCuracionPendiente(), isTrue);

    // Segundo arranque (Home consume la marca): no hay
    // nada que curar ni que volver a ofrecer.
    await perfil.consumirPinCuracionPendiente();
    expect(await perfil.autocurarPinDanado(), isFalse,
        reason: 'la curación es idempotente también con '
            'clave legada');
    expect(await perfil.pinCuracionPendiente(), isFalse,
        reason: 'la creación del PIN no se re-ofrece');
    expect(await perfil.getPinHash(), isNull);
  });

  test('P2-M1 · la migración de un guardado sano es '
      'mudanza: la legada desaparece y el PIN verifica',
      () async {
    final perfil = PerfilService.instance;
    final p = await SharedPreferences.getInstance();
    // Un v2 sano nace por la vía normal (sal en la clave
    // nueva) y se planta SOLO en la legada, como quedó
    // en los teléfonos viejos.
    final sano = await perfil.hashPinNuevo('1234');
    await p.setString(claveLegada, sano);
    await p.remove(claveNueva);

    expect(await perfil.getPinHash(), sano,
        reason: 'el guardado sano se lee de la legada');
    expect(p.getString(claveLegada), isNull,
        reason: 'migrar es mover: la legada no queda viva');
    expect(p.getString(claveNueva), sano);
    expect(await perfil.verificarPin('1234'), isTrue,
        reason: 'el PIN migrado entra como siempre');
    expect(await perfil.autocurarPinDanado(), isFalse,
        reason: 'lo sano no se cura');
  });

  test('H-13b · setPinHash con valor nuevo borra '
      'también la legada: el hash viejo no resucita',
      () async {
    final perfil = PerfilService.instance;
    final p = await SharedPreferences.getInstance();
    // La legada conserva un hash viejo (el roto de la
    // 1.35/1.36 sirve de «viejo») y se fija un PIN nuevo
    // por la vía normal.
    await p.setString(claveLegada, guardadoLiteralRoto);
    final nuevo = await perfil.hashPinNuevo('4321');
    await perfil.setPinHash(nuevo);
    expect(p.getString(claveNueva), nuevo);
    expect(p.getString(claveLegada), isNull,
        reason: 'fijar un PIN nuevo mueve el guardado: '
            'la legada no conserva el hash viejo');
    expect(await perfil.getPinHash(), nuevo,
        reason: 'la lectura devuelve el PIN nuevo, no '
            'el viejo de la legada');
    expect(await perfil.verificarPin('4321'), isTrue,
        reason: 'el PIN nuevo entra como siempre');
  });

  test('P2-M1 · setPinHash(null) borra las DOS claves',
      () async {
    final perfil = PerfilService.instance;
    final p = await SharedPreferences.getInstance();
    await p.setString(claveLegada, guardadoLiteralRoto);
    await perfil.setPinHash(null);
    expect(p.getString(claveLegada), isNull,
        reason: '«sin PIN» es sin PIN también en la '
            'legada');
    expect(p.getString(claveNueva), isNull);
    expect(await perfil.getPinHash(), isNull,
        reason: 'nada resucita tras el borrado');
  });
}
