/// 1.38 · Propuestas DES de la zona FLU, aprobadas por Jc
/// el 2026-11-21 e implementadas en la rama
/// gestion-138-desprop-flu:
///
/// - DES-FL-03: Inscribir deja solo la banda de sync y
///   una línea fina de progreso (3 dp, sin etiquetas) —
///   fuera la barra de pasos «Datos — Membresía — Foto».
///   La línea conserva el cálculo de completitud de la
///   barra (contrato sucesor de SL-3/G02-1: el progreso
///   deriva de las mismas validaciones del guardado).
/// - DES-FL-04: en Agregar pago, con el día sin cobros el
///   resumen en cero no se pinta; «Aún no hay cobros hoy»
///   lo dice una sola vez.
/// - DES-FL-05: en Invitados, el enlace a Reportes Plus
///   se pliega a un chip con contador junto a los filtros
///   y «Limpiar caducados» vive en la cabecera de la vista
///   de caducados.
/// - DES-FL-06: la celebración de la confirmación se
///   recoge: círculo de 72 dp e icono de 44.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/confirmacion_cobro.dart';
import 'package:ironbody_gym/ui/inscribir.dart';
import 'package:ironbody_gym/ui/invitados.dart' as ui_inv;
import 'package:ironbody_gym/ui/pago.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    // 1.50 (corr-cierre): la familia viva de los estilos
    // AppTexto es Manrope desde B5a-11; sin cargarla, el
    // texto cae a la fuente de reserva del host (glifos
    // anchos) y las filas desbordan en falso — el mismo
    // arreglo que P150-C aplicó a diseno_134_capturas y
    // este cierre a lote135_sl7 (G06-8c).
    final loaderManrope = FontLoader('Manrope');
    for (final f in [
      'Manrope-Regular.ttf',
      'Manrope-Medium.ttf',
      'Manrope-SemiBold.ttf',
      'Manrope-Bold.ttf',
      'Manrope-ExtraBold.ttf',
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderManrope.load();
  });

  testWidgets(
      'DES-FL-03 · Inscribir: sin barra de pasos; la línea '
      'fina refleja la completitud del guardado',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: InscribirScreen()));
    await jornadaDrenar(tester, vueltas: 10);

    // Sin etiquetas de pasos ni semántica de salto.
    expect(find.text('Foto · opcional'), findsNothing);
    expect(
        find.bySemanticsLabel('Ir al paso Datos'), findsNothing);
    expect(
        find.bySemanticsLabel('Ir al paso Membresía'),
        findsNothing);

    // La línea fina al abrir: Membresía nace completa (el
    // período por defecto vale para el guardado) y Foto
    // cuenta como completa por opcional; falta «Datos».
    final linea = find.byWidgetPredicate((w) =>
        w is LinearProgressIndicator && w.value != null);
    expect(linea, findsOneWidget);
    expect(
        (tester.widget(linea) as LinearProgressIndicator).value,
        closeTo(2 / 3, 0.01));

    // Con el nombre, «Datos» completa como en el guardado:
    // el progreso llega a 3/3 sin que vuelva ninguna barra.
    await tester.enterText(
        find.byType(TextField).first, 'Cliente Línea Progreso');
    await jornadaDrenar(tester, vueltas: 4);
    expect(
        (tester.widget(linea) as LinearProgressIndicator).value,
        closeTo(1.0, 0.01));
    expect(find.text('Foto · opcional'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'C-H3 Yunque 1.38 · Inscribir: un carnet no estándar '
      '(10 dígitos) no deja la línea de progreso en 2/3',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: InscribirScreen()));
    await jornadaDrenar(tester, vueltas: 10);

    final linea = find.byWidgetPredicate((w) =>
        w is LinearProgressIndicator && w.value != null);
    expect(linea, findsOneWidget);
    // Nombre + carnet de 10 dígitos (el caso real de la
    // 1.37.1): «Datos» debe contar completo igual que en
    // el guardado, que acepta el carnet tal cual.
    await tester.enterText(
        find.byType(TextField).at(0), 'Cliente Carnet Diez');
    await tester.enterText(
        find.byType(TextField).at(2), '0809062234');
    await jornadaDrenar(tester, vueltas: 4);
    expect(
        (tester.widget(linea) as LinearProgressIndicator).value,
        closeTo(1.0, 0.01),
        reason: 'C-H3: el progreso no exige validarCarnet; '
            'un carnet no estándar aceptado por el guardado '
            'marca «Datos» completo');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-FL-04 · Agregar pago sin cobros: el resumen en '
      'cero no se pinta y el vacío se dice una vez',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: PagoScreen()));
    await jornadaDrenar(tester, vueltas: 12);

    expect(find.text('Aún no hay cobros hoy'), findsOneWidget);
    // Las etiquetas del resumen del día no están.
    expect(find.text('Cobrado hoy'), findsNothing);
    expect(find.text('Pagos hoy'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-FL-05→V3 · Invitados: Reportes Plus es un chip '
      'pegado a la fila dual y «Limpiar cuentas vencidas» '
      'vive en la cabecera de su vista', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    ui_inv.conteoReportesPlusParaTest = () async => 2;
    ui_inv.servicioInvitadosParaTest = InvitadosService(
      rpc: (nombre, params) async {
        if (nombre == 'invitados_listar') {
          return {
            'invitados': [
              {
                'id': 'inv-cad',
                'nombre': 'Invitado Caducado',
                'telefono': '58112233',
                'estado': 'activo',
                'creado_en': '2026-10-01T10:00:00',
                'caduca_en': '2026-11-01T10:00:00',
                'dias_restantes': -19,
              },
            ],
          };
        }
        if (nombre == 'invitados_resumen') return null;
        throw Exception('RPC no simulada: $nombre');
      },
    );
    addTearDown(() {
      ui_inv.servicioInvitadosParaTest = null;
      ui_inv.conteoReportesPlusParaTest = null;
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
        home: ui_inv.InvitadosScreen(filtroInicial: 'caducados')));
    await jornadaDrenar(tester, vueltas: 12);

    // El Plus: chip con contador, no franja de TextButton.
    final etiquetaPlus = find.text('Reportes Plus por atender (2)');
    expect(etiquetaPlus, findsOneWidget);
    expect(
        find.ancestor(
            of: etiquetaPlus, matching: find.byType(ActionChip)),
        findsOneWidget);
    expect(
        find.ancestor(
            of: etiquetaPlus, matching: find.byType(TextButton)),
        findsNothing);

    // «Limpiar cuentas vencidas» (V3 §1.1, posición 6 de
    // la cabecera): presente y en la zona de cabecera —
    // por encima de la lista, no como franja entre las
    // tarjetas.
    final limpiar = find.widgetWithText(
        OutlinedButton, 'Limpiar cuentas vencidas');
    expect(limpiar, findsOneWidget);
    final yLimpiar = tester.getTopLeft(limpiar).dy;
    final yTarjeta =
        tester.getTopLeft(find.byType(Tarjeta).first).dy;
    expect(yLimpiar, lessThan(yTarjeta),
        reason: 'la acción vive en la cabecera de la vista');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'DES-FL-06 · la celebración de la confirmación mide '
      '72 dp con icono de 44', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(
      home: ConfirmacionCobroScreen(
        nombreCliente: 'Cliente Prueba',
        monto: '2.000 CUP',
        nuevoVencimiento: '20 de diciembre de 2026',
      ),
    ));
    await jornadaDrenar(tester, vueltas: 10);

    // El círculo de la celebración: el contenedor circular
    // que envuelve al check (la pantalla tiene otros
    // círculos: avatar, sellos).
    final circulo = find.ancestor(
      of: find.byIcon(Icons.check_circle_rounded),
      matching: find.byWidgetPredicate((w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).shape == BoxShape.circle),
    );
    expect(circulo, findsOneWidget);
    expect(tester.getSize(circulo), const Size(72, 72));
    final icono = tester.widget<Icon>(
        find.byIcon(Icons.check_circle_rounded));
    expect(icono.size, 44);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ARGON-RESTO-C (C4) · la línea de progreso obedece '
      'al personalizado: vacío baja a 2/3, válido vuelve '
      'a 3/3', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    jornadaViewport(tester);
    await tester.pumpWidget(
        const MaterialApp(home: InscribirScreen()));
    await jornadaDrenar(tester, vueltas: 10);

    double valorLinea() => (tester.widget(find.byWidgetPredicate(
            (w) => w is LinearProgressIndicator && w.value != null))
        as LinearProgressIndicator)
        .value!;

    // Datos completos con el período por defecto: 3/3.
    await tester.enterText(
        find.byType(TextField).first, 'Cliente Personalizado');
    await jornadaDrenar(tester, vueltas: 4);
    expect(valorLinea(), closeTo(1.0, 0.01));

    // Elegir «Personalizado…» en el selector de período:
    // sin días ni monto, la membresía deja de contar
    // como completa — la línea lo dice (2/3). Es el
    // contrato que el test retirado de la barra de pasos
    // fijaba y que FL-03 dejó sin cobertura al pasar a
    // la línea fina.
    final selector = find.byType(SelectorIronForm<String>);
    await tester.scrollUntilVisible(selector, 120,
        scrollable: find.byType(Scrollable).first);
    await jornadaDrenar(tester, vueltas: 4);
    await tester.tap(selector);
    await jornadaDrenar(tester, vueltas: 6);
    await tester.tap(find.text('Personalizado…'));
    await jornadaDrenar(tester, vueltas: 6);
    expect(find.widgetWithText(TextField, 'Días'),
        findsOneWidget);
    expect(valorLinea(), closeTo(2 / 3, 0.01),
        reason: 'personalizado sin días ni monto: la '
            'membresía no está completa según el guardado');

    // Con días y monto válidos, vuelve a 3/3.
    await tester.enterText(
        find.widgetWithText(TextField, 'Días'), '30');
    await tester.enterText(
        find.widgetWithText(TextField, 'Monto (CUP)'), '2000');
    await jornadaDrenar(tester, vueltas: 4);
    expect(valorLinea(), closeTo(1.0, 0.01),
        reason: 'personalizado válido: la membresía '
            'cuenta como completa otra vez');
    expect(tester.takeException(), isNull);
  });
}
