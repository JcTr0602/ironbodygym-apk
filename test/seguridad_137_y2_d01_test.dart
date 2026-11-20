/// Y2 · D-01 — PIN v2 malformado en campo (1.35/1.36).
///
/// La 1.35/1.36 guardaron PINs con el literal sin interpolar
/// `{_hashPinV2(pin, salt)}` como tercera parte del v2. Ese
/// guardado NUNCA verifica: el usuario teclea su PIN correcto
/// y el código base lo cuenta como fallo, quemando la escala
/// de esperas (1/5/15/30/60 min). Fijado aquí con la API que
/// ya existía (verificarPin / getPinFallos /
/// pinBloqueoRestante): con el guardado dañado, verificarPin
/// devuelve false SIN contar el intento como fallo y SIN
/// disparar bloqueo; los caminos sanos (v1, v2 bueno) cuentan
/// sus fallos exactamente como antes.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// El guardado roto exacto que la 1.35/1.36 dejó en campo:
/// prefijo v2, una sal, y el literal sin interpolar.
const guardadoLiteralRoto =
    r'v2$0123456789abcdef0123456789abcdef${_hashPinV2(pin, salt)}';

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

  test('D-01 · con el guardado v2 malformado, los intentos '
      'NO cuentan como fallos ni disparan la espera', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);

    // Seis intentos con el PIN que el usuario cree correcto:
    // en el código base el 5.º ya disparaba la espera de 1 min
    // y el contador de ciclos quedaba quemado.
    for (var i = 0; i < 6; i++) {
      expect(await perfil.verificarPin('1234'), isFalse,
          reason: 'el guardado dañado nunca verifica (intento $i)');
    }
    expect(await perfil.getPinFallos(), 0,
        reason: 'un PIN dañado no es un fallo del usuario');
    expect(await perfil.pinBloqueoRestante(), Duration.zero,
        reason: 'sin espera de bloqueo por el guardado dañado');
    expect(await perfil.getPinHash(), guardadoLiteralRoto,
        reason: 'el guardado no se toca: la salida es repararlo '
            'u «Olvidé mi PIN», no reescribirlo en silencio');
  });

  test('D-01 · v2 con la tercera parte corta tampoco cuenta',
      () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(r'v2$0123456789abcdef$abc123');
    expect(await perfil.verificarPin('1234'), isFalse);
    expect(await perfil.getPinFallos(), 0);
    expect(await perfil.pinBloqueoRestante(), Duration.zero);
  });

  test('D-01 · camino sano intacto: un v2 bueno con PIN '
      'erróneo SÍ cuenta el fallo, como siempre', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(await perfil.hashPinNuevo('1234'));
    expect(await perfil.verificarPin('9999'), isFalse);
    expect(await perfil.getPinFallos(), 1,
        reason: 'los PIN reales equivocados siguen contando');
    expect(await perfil.verificarPin('1234'), isTrue);
    expect(await perfil.getPinFallos(), 0,
        reason: 'acertar limpia el contador, como siempre');
  });

  test('D-01 · camino sano intacto: un v1 con PIN erróneo '
      'cuenta el fallo y con el correcto verifica', () async {
    final perfil = PerfilService.instance;
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    await perfil.setPinHash(v1);
    expect(await perfil.verificarPin('9999'), isFalse);
    expect(await perfil.getPinFallos(), 1);
    expect(await perfil.verificarPin('1234'), isTrue);
  });
}
