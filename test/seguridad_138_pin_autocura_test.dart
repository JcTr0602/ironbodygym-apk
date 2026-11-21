/// 1.38 — AUTOCURACIÓN del PIN v2 malformado de la
/// 1.35/1.36.
///
/// La 1.37 detectó el daño (Y2 D-01) pero no lo curó: el
/// entrenador quedaba atrapado en la pantalla de bloqueo
/// y solo salía por «Olvidé mi PIN» (cerrar la sesión,
/// purgar y volver con la contraseña). La 1.38 descarta
/// el guardado malformado como «sin PIN válido» en el
/// arranque (autocurarPinDanado, invocado por Home antes
/// de la revisión de bloqueo): sin hash no hay bloqueo,
/// la sesión sigue viva y queda una marca discreta para
/// presentarle crear un PIN nuevo una sola vez.
///
/// Aquí: la curación a nivel de servicio (descarta solo
/// el malformado, no toca el sano, no inventa marca sin
/// daño, no se repite) y el flujo completo de creación
/// tras curar (el diálogo de primera vez guarda un v2
/// sano que verifica, y la entrada con ese PIN funciona).
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/dialogo_pin.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// El guardado roto exacto que la 1.35/1.36 dejó en
/// campo: prefijo v2, una sal, y el literal sin
/// interpolar `{_hashPinV2(pin, salt)}` como 3.ª parte.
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

  test('1.38 · el guardado malformado se descarta como '
      '«sin PIN» y deja la marca de presentación', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);

    expect(await perfil.autocurarPinDanado(), isTrue,
        reason: 'había daño y se curó');
    expect(await perfil.getPinHash(), isNull,
        reason: 'sin hash no hay bloqueo posible: la '
            'revisión de Home ya no puede atraparlo');
    expect(await perfil.pinGuardadoDanado(), isFalse);
    expect(await perfil.pinCuracionPendiente(), isTrue,
        reason: 'la marca discreta para presentarle crear '
            'un PIN nuevo en el acto');
  });

  test('1.38 · la curación no se repite: el segundo '
      'arranque no cura ni vuelve a marcar', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);
    expect(await perfil.autocurarPinDanado(), isTrue);
    // Home presenta el flujo y consume la marca.
    await perfil.consumirPinCuracionPendiente();
    expect(await perfil.pinCuracionPendiente(), isFalse);

    // Segundo arranque: ya no hay guardado que curar.
    expect(await perfil.autocurarPinDanado(), isFalse);
    expect(await perfil.pinCuracionPendiente(), isFalse,
        reason: 'la creación no se vuelve a ofrecer');
  });

  test('1.38 · un PIN sano (v2) NO se toca ni deja marca',
      () async {
    final perfil = PerfilService.instance;
    final sano = await perfil.hashPinNuevo('1234');
    await perfil.setPinHash(sano);

    expect(await perfil.autocurarPinDanado(), isFalse);
    expect(await perfil.getPinHash(), sano,
        reason: 'el guardado sano queda byte a byte igual');
    expect(await perfil.pinCuracionPendiente(), isFalse);
    expect(await perfil.verificarPin('1234'), isTrue,
        reason: 'entra como siempre');
  });

  test('1.38 · un PIN sano legado (v1) NO se toca ni '
      'deja marca', () async {
    final perfil = PerfilService.instance;
    // v1: sha256('ironbody-pin-1234') sin prefijo v2,
    // como lo plantan los tests de la 1.37.
    final v1 = sha256.convert(utf8.encode('ironbody-pin-1234')).toString();
    await perfil.setPinHash(v1);
    expect(await perfil.autocurarPinDanado(), isFalse);
    expect(await perfil.getPinHash(), v1,
        reason: 'el v1 sano queda intacto');
    expect(await perfil.pinCuracionPendiente(), isFalse);
    expect(await perfil.verificarPin('1234'), isTrue,
        reason: 'entra como siempre');
  });

  test('1.38 · sin PIN no hay curación ni marca', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(null);
    expect(await perfil.autocurarPinDanado(), isFalse);
    expect(await perfil.getPinHash(), isNull);
    expect(await perfil.pinCuracionPendiente(), isFalse);
  });

  test('1.38 · la curación también limpia la escala de '
      'esperas que el daño hubiera alimentado', () async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);
    // Estado de bloqueo heredado de la época del daño.
    final p = await SharedPreferences.getInstance();
    await p.setInt('seg_pin_fallos', 4);
    expect(await perfil.autocurarPinDanado(), isTrue);
    expect(await perfil.getPinFallos(), 0,
        reason: 'los fallos contra un PIN imposible no '
            'son del usuario');
    expect(await perfil.pinBloqueoRestante(), Duration.zero);
  });

  testWidgets('1.38 · flujo completo: tras curar, el '
      'diálogo de crear PIN (el de primera vez) guarda un '
      'PIN que verifica y la entrada funciona',
      (tester) async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);
    expect(await perfil.autocurarPinDanado(), isTrue);

    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })),
    ));
    final futuro = mostrarCrearPinTrasCuracion(ctx);
    await tester.pumpAndSettle();

    // El texto que ve es el de crear su PIN por primera
    // vez: sin daño, sin error, sin «reparar».
    expect(find.text('Crear PIN rápido'), findsOneWidget);
    expect(find.textContaining('dañado'), findsNothing);
    expect(find.textContaining('Reparar'), findsNothing);

    await tester.enterText(
        find.widgetWithText(TextField, 'PIN (4 dígitos)'), '2468');
    await tester.enterText(
        find.widgetWithText(TextField, 'Repite el PIN'), '2468');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(await futuro, isTrue, reason: 'se creó el PIN');
    final guardado = await perfil.getPinHash();
    expect(guardado, isNotNull);
    expect(PerfilService.esPinGuardadoV2Malformado(guardado),
        isFalse,
        reason: 'el PIN nuevo es un v2 sano');
    expect(await perfil.verificarPin('2468'), isTrue,
        reason: 'la entrada con el PIN nuevo funciona');
    expect(await perfil.verificarPin('0000'), isFalse);
  });

  testWidgets('1.38 · si cancela la creación, no se '
      'guarda nada y no queda atrapado', (tester) async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);
    expect(await perfil.autocurarPinDanado(), isTrue);

    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })),
    ));
    final futuro = mostrarCrearPinTrasCuracion(ctx);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    expect(await futuro, isFalse);
    expect(await perfil.getPinHash(), isNull,
        reason: 'sigue sin PIN (podrá crearlo en Ajustes) '
            'y sin bloqueo que lo atrape');
  });

  // ARGON-138 P2-B2: la creación tras la curación se
  // CONFIRMA, como en Ajustes («PIN configurado»): sin
  // el aviso no se sabía si el PIN había quedado puesto.
  testWidgets('1.38 · tras crear el PIN, se confirma con '
      '«PIN configurado»', (tester) async {
    final perfil = PerfilService.instance;
    await perfil.setPinHash(guardadoLiteralRoto);
    expect(await perfil.autocurarPinDanado(), isTrue);

    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })),
    ));
    final futuro = mostrarCrearPinTrasCuracion(ctx);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'PIN (4 dígitos)'), '2468');
    await tester.enterText(
        find.widgetWithText(TextField, 'Repite el PIN'), '2468');
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(await futuro, isTrue);
    expect(find.text('PIN configurado'), findsOneWidget,
        reason: 'la confirmación de la casa, la misma de '
            'Ajustes');
    await tester.pump(const Duration(seconds: 5));
  });

  // ARGON-138 P2-B2: durante la verificación asíncrona
  // del PIN actual, «Guardar» no admite un segundo
  // toque: la verificación corre una sola vez y el pop
  // no puede caer sobre la ruta de debajo.
  testWidgets('1.38 · doble toque en «Guardar» durante la '
      'verificación: una sola verificación', (tester) async {
    var verificaciones = 0;
    final compuerta = Completer<bool>();
    ({String accion, String pin1, String pin2})? res;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () async {
              res = await showDialog<
                  ({String accion, String pin1, String pin2})>(
                context: ctx,
                builder: (_) => DialogoConfigurarPin(
                  tienePin: true,
                  verificarActual: (pin) {
                    verificaciones++;
                    return compuerta.future;
                  },
                  quitarPinActual: () async {},
                ),
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'PIN actual'), '1234');
    await tester.enterText(
        find.widgetWithText(TextField, 'PIN (4 dígitos)'), '5678');
    await tester.enterText(
        find.widgetWithText(TextField, 'Repite el PIN'), '5678');
    await tester.tap(find.text('Guardar'));
    await tester.pump();
    expect(verificaciones, 1);
    await tester.tap(find.text('Guardar'), warnIfMissed: false);
    await tester.pump();
    expect(verificaciones, 1,
        reason: 'el segundo toque cae sobre el botón ya '
            'inhabilitado por la guarda');
    compuerta.complete(true);
    await tester.pumpAndSettle();
    expect(res?.accion, 'guardar');
    expect(res?.pin1, '5678');
  });
}
