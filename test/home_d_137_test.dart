/// 1.37 (HOME-D1…D13) — el rediseño de la pantalla
/// principal adjudicado en ARGON-137-HOME, probado
/// contra los fallos E1…E13.
///
/// 1.38 (decisión de Jc, 2026-11-20): el CUERPO de la
/// principal vuelve al diseño de la 1.36 — se
/// revierten D1 (anatomía de filas), D3 (numeración
/// de zonas), D5 (cifras), D10 (chip de turno, salvo
/// su contraste) y D11 (celdas), y la gráfica de 7
/// días sale del todo (D7 sin objeto). Se CONSERVAN:
/// D2 (tonal), D6 (mini-celdas a igual alto), D8/D9
/// (el Dock se queda tal como está, palabra de Jc),
/// D12 (cero honesto del entrenador) y D13
/// (DialogoApp). Los contratos de fuente de abajo
/// codifican esa decisión vigente, no la de Argón.
///
/// - D2: el estilo tonal de la casa resuelve a
///   secondaryContainer (nunca el naranja pleno del
///   tema) y la variante rellena conserva la marca.
/// - D8: el Dock del dueño a 360 dp enseña las 6
///   etiquetas COMPLETAS y la celda de «Suplemento»
///   es más ancha que la de «Pase» (flex por layout).
/// - D9: la insignia de urgencias NO se pinta en el
///   pilar activo y SÍ desde otro pilar.
/// - D3/D5/D6/D10/D12/D13: contratos de fuente (la
///   casa ya cubre así lo que el arnés no aterriza:
///   fase4_mostrador, «contrato de fuente»). La Home
///   ensamblada NO se monta aquí: su arnés (campo135)
///   ya trae un fallo preexistente adjudicado en la
///   integración (§3a F1, «Home en el cero») y el
///   montaje repetido se bloquea en la BD; la geometría
///   fina la juzga la compuerta visual del coordinador
///   sobre capturas del banco.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/marco.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _fuente(String ruta) => File(ruta).readAsStringSync();

void _testsD2() {
  testWidgets('HOME-D2: el tonal de la casa es tonal '
      'de verdad en los dos temas de producción', (t) async {
    for (final tema in [AppTema.sol(), AppTema.tacticoOscuro()]) {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(
        theme: tema,
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        }),
      ));
      await t.pump(const Duration(milliseconds: 300));
      final esquema = Theme.of(ctx).colorScheme;
      final tonal = AppTema.estiloBotonTonal(ctx);
      expect(tonal.backgroundColor?.resolve(<WidgetState>{}),
          esquema.secondaryContainer,
          reason: 'el tonal resuelve al contenedor '
              'secundario del esquema, por brillo');
      expect(tonal.backgroundColor?.resolve(<WidgetState>{}),
          isNot(AppColores.naranja),
          reason: 'el tonal NO hereda el naranja pleno '
              'del tema (E2)');
      expect(tonal.foregroundColor?.resolve(<WidgetState>{}),
          esquema.onSecondaryContainer);
      // La variante RELLENA conserva su tema de marca.
      final relleno = Theme.of(ctx).filledButtonTheme.style;
      expect(relleno?.backgroundColor?.resolve(<WidgetState>{}),
          AppColores.naranja);
      expect(relleno?.foregroundColor?.resolve(<WidgetState>{}),
          AppColores.sobreMarca);
    }
  });

  test('HOME-D2: los 10 usos tonales llevan el estilo '
      'de la casa (contrato de fuente)', () {
    // Reconciliado en INT-E3 citando E3-F (dirección
    // F-A, pieza P4): la ficha pierde su único tonal —
    // era el botón de la «Renovación rápida», retirado
    // porque duplicaba el Renovar de la barra fija (un
    // solo Renovar en toda la ficha). ficha.dart queda
    // en 0 y el total baja a 10.
    const sitios = {
      'lib/ui/congelaciones.dart': 1,
      'lib/ui/ficha.dart': 0,
      'lib/ui/ficha_congelacion.dart': 2,
      'lib/ui/listas.dart': 1,
      'lib/ui/por_decidir.dart': 1,
      'lib/ui/servicios.dart': 1,
      'lib/ui/servicios_admin.dart': 1,
      'lib/ui/servicios_estadisticas.dart': 1,
      'lib/ui/suplementos.dart': 2,
    };
    var total = 0;
    sitios.forEach((ruta, esperado) {
      final n = 'AppTema.estiloBotonTonal'
          .allMatches(_fuente(ruta))
          .length;
      expect(n, esperado, reason: '$ruta: usos tonales '
          'con el estilo de la casa');
      total += n;
    });
    expect(total, 10);
    // Y ningún FilledButton.tonal queda sin estilo en
    // toda lib/ (cada tonal/tonalIcon va acompañado).
    // El censo cuenta CONSTRUCTORES (con paréntesis),
    // no las menciones en comentarios.
    var tonales = 0;
    final patron = RegExp(r'FilledButton\.tonal(Icon)?\(');
    for (final f in Directory('lib/ui')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      tonales += patron.allMatches(f.readAsStringSync()).length;
    }
    expect(tonales, 10,
        reason: 'el censo de tonales baja a 10 con F-A: '
            'el constructor retirado es el mismo tonal '
            'de la ficha (la «Renovación rápida»)');
  });
}

void _testsD8D9() {
  testWidgets('HOME-D8: Dock del dueño a 360 dp con '
      'las 7 etiquetas completas y flex por layout '
      '(1.41: la 7ª es «Recogida», fuera de la banda)',
      (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: Column(children: [
          DockMostrador(
            esDueno: true,
            onCobrar: () {},
            onServicio: () {},
            onPase: () {},
            onInscribir: () {},
            onSuplemento: () {},
            onGasto: () {},
            onRecogida: () {},
          ),
        ]),
      ),
    ));
    await t.pump();
    for (final etiqueta in [
      'Cobrar',
      'Recogida',
      'Servicio',
      'Pase',
      'Inscribir',
      'Suplemento',
      'Gasto',
    ]) {
      expect(find.text(etiqueta), findsOneWidget,
          reason: 'etiqueta completa: $etiqueta');
    }
    expect(find.text('Suplem.'), findsNothing);
    // El reequilibrio es de LAYOUT: la celda de la
    // etiqueta larga es más ancha que la de la corta.
    final anchoSuplemento =
        t.getSize(find.byKey(const ValueKey('dock-suplemento'))).width;
    final anchoPase =
        t.getSize(find.byKey(const ValueKey('dock-pase'))).width;
    expect(anchoSuplemento, greaterThan(anchoPase),
        reason: 'flex 8 (Suplemento) > flex 4 (Pase)');
    expect(t.takeException(), isNull,
        reason: 'el Dock no desborda a 360 dp');
  });

  testWidgets('HOME-D9: la insignia de urgencias se '
      'suprime en el pilar activo y vive en los demás',
      (t) async {
    Widget barra(int activo) => MaterialApp(
          theme: AppTema.tacticoOscuro(),
          home: Scaffold(
            bottomNavigationBar: BarraPilares(
              activo: activo,
              esDueno: true,
              urgencias: 5,
              onTap: (_) {},
            ),
          ),
        );
    await t.pumpWidget(barra(0));
    await t.pump();
    expect(find.text('5'), findsNothing,
        reason: 'en Mostrador (activo) la insignia no '
            'se anuncia a sí misma (E9)');
    await t.pumpWidget(barra(1));
    await t.pump();
    expect(find.text('5'), findsOneWidget,
        reason: 'desde Clientes el conteo reaparece '
            'intacto');
  });
}

void _testsContratosFuente() {
  test('1.38 (restauración del diseño, decisión de Jc '
      '2026-11-20): contratos de fuente de home.dart', () {
    final home = _fuente('lib/ui/home.dart');
    // La principal vuelve al diseño de la 1.36: los
    // rótulos de zona RECUPERAN su numeración literal
    // (revierte HOME-D3 de Argón).
    // E3-G (dirección G-A aprobada por Jc el 2026-11-26,
    // REDISENO_PRINCIPAL_MEDALLAS.md §3): la
    // organización nueva JUBILA los rótulos numerados —
    // cada bloque se nombra por lo que es («TE ESPERA»
    // el de la acción, «EL DINERO» la banda) y
    // _etiquetaZona desaparece de la principal.
    expect(home.contains('_etiquetaZona('), isFalse,
        reason: 'G-A: fuera los rótulos numerados');
    // (Las frases sobreviven solo en el comentario que
    // documenta su jubilación; el contrato es la
    // LLAMADA al pintor jubilado.)
    expect(home.contains("_etiquetaZona('1 · El dinero de hoy'"),
        isFalse);
    expect(home.contains("_etiquetaZona('2 · Requiere tu acción'"),
        isFalse);
    expect(home.contains("_etiquetaZona('3 · Tu mes'"), isFalse);
    expect(home.contains("'EL DINERO'"), isTrue,
        reason: 'la banda se nombra por lo que es');
    expect(home.contains("'TE ESPERA'"), isTrue,
        reason: 'el bloque de la acción se nombra por '
            'lo que es');
    // Las cifras vuelven a su forma de la 1.36
    // (36/w800 la del dinero, 21/w800 la del pulso;
    // revierte HOME-D5).
    expect(home.contains('fontSize: 36'), isTrue);
    expect(home.contains('fontSize: 21'), isTrue);
    expect(home.contains('FontWeight.w800'), isTrue);
    // D13 SE CONSERVA: cero AlertDialog crudos; los
    // diálogos van sobre DialogoApp.
    expect('AlertDialog('.allMatches(home).length, 0,
        reason: 'los 6 diálogos van sobre DialogoApp');
    expect('DialogoApp('.allMatches(home).length,
        greaterThanOrEqualTo(6));
    // D6 SE CONSERVA: mini-celdas con IntrinsicHeight
    // + stretch.
    expect(home.contains('IntrinsicHeight('), isTrue);
    expect(home.contains('CrossAxisAlignment.stretch'), isTrue);
    // Del D10 se conserva SOLO el contraste: «Abrir
    // turno» sobre exitoOscuro y los valores con el
    // token de texto por brillo. El chip de turno
    // vuelve al artesanal de la 1.36, con sus glifos
    // (revierte el resto de HOME-D10).
    expect(home.contains('backgroundColor: AppColores.exitoOscuro'),
        isTrue);
    expect(home.contains('AppColores.exitoTexto(context)'), isTrue,
        reason: 'valores con el token de texto por brillo');
    expect(home.contains('AppColores.alertaTexto(context)'), isTrue);
    expect(home.contains('Widget _chipTurnoTexto('), isTrue);
    expect(home.contains('BorderRadius.circular(20)'), isTrue);
    expect(home.contains('Abierto ✓'), isTrue);
    expect(home.contains('Cerrado ⏳'), isTrue);
    // D12 SE CONSERVA: el estado cero del entrenador
    // existe con su clave y su puerta a Turnos.
    expect(home.contains("ValueKey('hoy-entrenador-cero')"),
        isTrue);
    expect(home.contains('Día en cero por ahora'), isTrue);
    // Las filas de atención y de WhatsApp vuelven a
    // la anatomía de la 1.36 (icono suelto de 20 +
    // contador en tituloPagina); fuera la anatomía
    // única de badge de la 1.37 (revierte HOME-D1).
    // 1.39 (principal nueva, decisión de Jc): las
    // filas de atención se funden en la TIRA
    // SEGMENTADA de una tarjeta (pieza de la
    // Propuesta 2 de Gemini en el híbrido aprobado):
    // _filaAtencion se jubila y la fila de WhatsApp
    // conserva su título y su sitio bajo la tira.
    expect(home.contains('Widget _filaZona('), isFalse);
    expect(home.contains('Widget _filaAtencion('), isFalse,
        reason: '1.39: las filas de atención son la '
            'tira segmentada');
    expect(home.contains('Widget _tiraSegmentadaAlertas('),
        isTrue);
    expect(home.contains('Bandeja WhatsApp · Avisos de hoy'),
        isTrue);
    // La cabecera del Buzón vuelve al icono suelto de
    // 20 (revierte el badge de Buzón B).
    // E3-G: la clave hoy-buzon se jubila con la tarjeta
    // propia — el Buzón es una ZONA del bloque Acción
    // (su rótulo «Buzón» vive dentro de la tarjeta
    // fundida, sin llave de tarjeta).
    expect(home.contains("ValueKey('hoy-buzon')"), isFalse,
        reason: 'G-A: el Buzón ya no es tarjeta propia');
    expect(home.contains("Text('Buzón'"), isTrue,
        reason: 'la zona del Buzón se nombra dentro del '
            'bloque Acción');
    // Las celdas financieras vuelven a la superficie
    // de la 1.36 (revierte HOME-D11).
    // E3-G: los filetes internos de la banda grafito
    // van con el token de la barra (fantasmaBarra), no
    // con el alfa 0.5 de las tarjetas claras.
    expect(home.contains('Widget _celdaFinanciera('), isFalse);
    expect(home.contains('AppColores.fantasmaBarra'), isTrue,
        reason: 'la voz tenue de la banda es el token '
            'de la casa sobre grafito');
    // La gráfica de los últimos 7 días SALE de la
    // principal (decisión de Jc, 2026-11-20): ni las
    // barras artesanales de la 1.36 ni la pieza en
    // grafito de la 1.37 (HOME-D7 queda sin objeto).
    expect(home.contains('Widget _semanaDueno('), isFalse);
    expect(home.contains('_semanaDueno()'), isFalse,
        reason: 'ni la definición ni la llamada: la '
            'gráfica salió (la mención en el comentario '
            'tumba no cuenta)');
    expect(home.contains('GraficoBarrasDiarias('), isFalse);
    // G8: la franja de contexto va compacta (diana de
    // 36 dp para el botón de personalizar).
    expect(home.contains('minWidth: 36, minHeight: 36'), isTrue);
    expect(home.contains('AppColores.exitoTexto'), isTrue,
        reason: 'sanity: la lectura de fuente funciona');
  });

  test('1.38: el Dock de la 1.37 SE QUEDA (palabra de '
      'Jc): marco.dart conserva su flex por layout', () {
    final marco = _fuente('lib/ui/marco.dart');
    // Cierre 1.43: el Yunque de la 1.43 (E-02, commit
    // 7261364) repartió el flex del Dock del dueño
    // (83/102) para cumplir 48 dp de ancho por acción;
    // el guardián fija los valores vigentes de esa
    // pieza aprobada, no los de la 1.37.
    expect(marco.contains('flex: esDueno ? 83 : 1'), isTrue,
        reason: 'el Dock A no se restaura: es la única '
            'pieza del rediseño que Jc aprueba');
    expect(marco.contains("'dock-suplemento'"), isTrue,
        reason: 'la acción de Suplemento sigue en el '
            'Dock (su clave viaja como parámetro)');
  });

  test('HOME-D4: la fila de arqueo ya no repite el '
      '«por recoger» del total (contrato de fuente)', () {
    final pd = _fuente('lib/ui/por_decidir.dart');
    expect(pd.contains("por recoger'"), isFalse,
        reason: 'ningún título de fila cierra en '
            '«por recoger»');
    expect(pd.contains("'Efectivo de \${e['nombre'] ?? ''}'"),
        isTrue);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'dummy');
  });

  setUp(() async {
    final dir = await getDatabasesPath();
    final dbPath = p.join(dir, 'ironbody.db');
    try {
      await File(dbPath).delete();
    } catch (_) {}
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
  });

  _testsD2();
  _testsD8D9();
  _testsContratosFuente();
}
