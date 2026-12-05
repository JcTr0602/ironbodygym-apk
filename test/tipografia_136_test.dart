/// 1.36 · S2-SISTEMA-TIPOGRAFÍA: sellos de las filas
/// 136-295…136-318 (auditoría exclusiva de tipografía).
///
/// - 136-313: censo de tamaños fuera de la escalera cerrada.
/// - 136-314: contrato de roles tabulares + FilaLibro.
/// - 136-315: censo de pesos cerrados (sin w800/w900).
/// - 136-316: frontera de familias declarada en el tema.
/// - 136-317: batería ×1,45 «sin elipsis en el dato».
/// - 136-318: espacio duro en la composición de importes
///   e interlineado display ≥ línea natural (1,20).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart' show fmtMontoConMoneda;
import 'package:ironbody_gym/ui/cierre_nomina_imagen.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

String _fuente(String ruta) => File(ruta).readAsStringSync();

Iterable<File> _dartLib() => Directory('lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

void main() {
  group('136-314 · el dinero nace tabular', () {
    test('todo rol que pinta importes declara tabularFigures', () {
      for (final rol in [
        AppTexto.display,
        AppTexto.displayPequeno,
        AppTexto.metrica,
        AppTexto.tituloPagina, // 136-295: era el único sin la línea
        AppTexto.cifraFila, // 136-313: escalón nuevo de fila
        AppTexto.pinDigitos,
      ]) {
        expect(rol.fontFeatures,
            contains(const FontFeature.tabularFigures()),
            reason: 'rol sin tnum: $rol');
      }
    });

    testWidgets('FilaLibro pinta su monto tabular por defecto (136-296)',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: FilaLibro(concepto: 'Cuota', monto: '1 400 CUP'),
        ),
      ));
      final texto = tester.widget<Text>(find.text('1 400 CUP'));
      expect(texto.style!.fontFeatures,
          contains(const FontFeature.tabularFigures()));
      expect(texto.style!.fontSize, 14);
      expect(texto.style!.fontWeight, FontWeight.bold);
    });
  });

  group('136-313 · escalera cerrada con censo', () {
    test('roles re-nivelados: AppBar 20, sección y panel con rol propio',
        () {
      expect(AppTexto.tituloPagina.fontSize, 20);
      expect(AppTexto.titulo.fontSize, 18);
      expect(AppTexto.cabeceraSeccion.fontSize, 15);
      expect(AppTexto.cabeceraPanel.fontSize, 12);
      expect(AppTexto.cabeceraPanel.letterSpacing, 1.6,
          reason: 'el tracking 1.6 declarado UNA vez (136-306)');
      expect(AppTexto.cifraFila.fontSize, 14);
      final tema = AppTema.sol();
      expect(tema.appBarTheme.titleTextStyle!.fontSize, 20,
          reason: 'la AppBar titula con tituloPagina (136-305)');
    });

    test('censo: ningún fontSize literal fuera de la escalera', () {
      final escalera = {11.0, 12.0, 13.0, 14.0, 15.0, 18.0};
      // Excepciones NOMBRADAS (136-306/313): marca/glifo y
      // subsistema de salida-imagen (papel fijo delimitado
      // por 136-263), y tamaños derivados de un parámetro.
      const excepciones = {
        // arranque_marca.dart salió de las excepciones el
        // 2026-11-18 (campo de Jc): su literal de 44 era el
        // wordmark en texto; la marca de arranque es ahora
        // el logo del gym y el archivo cumple sin excepción.
        'lib/ui/ficha_secciones.dart', // 64: glifo/inicial de marca
        'lib/ui/cierre_nomina_imagen.dart', // subsistema imagen
        'lib/ui/tarjeta_imagen.dart', // subsistema imagen
        // 1.36 (cierre de Aplica-136): tarjetas_wa es el
        // subsistema de imagen de las tarjetas de WhatsApp
        // (136-291…294): lienzo fijo 4:5 con escala propia de
        // captura (TJ-01), misma doctrina que las dos de arriba.
        'lib/ui/tarjetas_wa.dart', // subsistema imagen (tarjetas WA)
      };
      final patron = RegExp(r'fontSize:\s*([0-9]+(?:\.[0-9]+)?)');
      final fallos = <String>[];
      // Excepción NOMBRADA por sitio (reconciliación 1.36):
      // la composición de campo aprobada de la principal
      // pinta la cifra héroe del cobrado de hoy a 36 y el
      // título del pulso a 21 con copyWith sobre los roles
      // display/tituloPagina — figuras de composición, no
      // texto de la escalera. Solo esos dos valores y solo
      // en home.dart, con conteo exacto para que la
      // excepción no crezca en silencio.
      // Re-fijado en la reconciliación 1.37 citando HOME-D5
      // (137-46): el rediseño de la principal eliminó los dos
      // sitios (la cifra va con AppTexto.display y el pulso
      // con su rol); la excepción queda en CERO — cualquier
      // literal 36/21 nuevo en home.dart rompe el censo.
      // Re-fijado en la integración 1.38: la restauración de
      // la principal (pieza alcance, decisión de Jc del
      // 2026-11-20: vuelve el diseño 1.36) trae de vuelta la
      // composición de campo — la cifra héroe a 36 y el
      // título del pulso a 21 — y la excepción vuelve a su
      // conteo exacto de 2 sitios, ni uno más.
      final sitiosHome = {36.0, 21.0};
      var sitiosHomeVistos = 0;
      // Excepción NOMBRADA por sitio (1.45, Acciones
      // rápidas variante A aprobada por Jc): el héroe
      // «COBRAR MES» de la hoja de acciones pinta su
      // etiqueta a 16 y su importe a 12.5 con copyWith
      // sobre los roles — figuras de composición del
      // botón héroe, no texto de la escalera. Solo esos
      // dos valores y solo en buscar.dart, con conteo
      // exacto de 2 sitios, ni uno más.
      final sitiosBuscar = {16.0, 12.5};
      var sitiosBuscarVistos = 0;
      for (final f in _dartLib()) {
        if (f.path == 'lib/ui/diseno.dart') continue;
        if (excepciones.contains(f.path)) continue;
        for (final m in patron.allMatches(f.readAsStringSync())) {
          final v = double.parse(m.group(1)!);
          if (f.path == 'lib/ui/home.dart' &&
              sitiosHome.contains(v)) {
            sitiosHomeVistos++;
            continue;
          }
          if (f.path == 'lib/ui/buscar.dart' &&
              sitiosBuscar.contains(v)) {
            sitiosBuscarVistos++;
            continue;
          }
          if (!escalera.contains(v)) {
            fallos.add('${f.path}: fontSize $v');
          }
        }
      }
      // Re-fijado en la integración 1.41 citando la
      // pieza 8 (veredicto de Jc 2026-11-30): la fila
      // «Pagaron el mes» del entrenador suma su cifra
      // protagonista a 36 con la misma composición que
      // la cifra héroe — la excepción queda en 3 sitios
      // exactos (36 héroe, 36 Pagaron-el-mes, 21 pulso);
      // un cuarto sitio rompería el censo.
      expect(sitiosHomeVistos, 3,
          reason: 'la excepción de home.dart son sus 3 '
              'sitios declarados: la cifra héroe a 36 y el '
              'título del pulso a 21 de la restauración 1.38 '
              '(diseño 1.36, decisión de Jc 2026-11-20) más '
              'la cifra a 36 de «Pagaron el mes» del '
              'entrenador (1.41, pieza 8); un cuarto sitio '
              'rompería el censo');
      expect(sitiosBuscarVistos, 2,
          reason: 'la excepción de buscar.dart son sus 2 '
              'sitios declarados del héroe «COBRAR MES» de '
              'Acciones rápidas A (1.45): la etiqueta a 16 '
              'y el importe a 12.5; un tercer sitio '
              'rompería el censo');
      expect(fallos, isEmpty, reason: fallos.join('\n'));
    });

    test('censo: el tracking 1.6 no vive fuera del rol cabeceraPanel', () {
      // Excepción nombrada (cierre de Aplica-136): el subsistema
      // de imagen de tarjetas WA (lienzo fijo, escala propia).
      const excepciones = {'lib/ui/tarjetas_wa.dart'};
      for (final f in _dartLib()) {
        if (f.path == 'lib/ui/diseno.dart') continue;
        if (excepciones.contains(f.path)) continue;
        expect(f.readAsStringSync().contains('letterSpacing: 1.6'),
            isFalse,
            reason: '${f.path} sobrescribe el tracking de panel');
      }
    });
  });

  group('136-315 · pesos cerrados', () {
    test('censo: ni w800 ni w900 en lib/ (lista blanca vacía)', () {
      // Excepción nombrada (cierre de Aplica-136): el
      // subsistema de imagen de tarjetas WA (136-291…294) pinta
      // un PÓSTER de lienzo fijo con su escala display propia
      // (diseño aprobado por Jc); los pesos cerrados gobiernan
      // el texto de la UI, no el papel de salida — misma
      // doctrina que las excepciones del censo de fontSize.
      const excepciones = {'lib/ui/tarjetas_wa.dart'};
      // Excepción NOMBRADA por sitio (reconciliación 1.36):
      // los mismos dos sitios de la composición de campo de
      // la principal (cifra héroe y título del pulso) llevan
      // w800 por copyWith sobre los roles display. Conteo
      // exacto: ni uno más; w900 sigue prohibido en todas
      // partes.
      // Re-fijado en la reconciliación 1.37 citando HOME-D5
      // (137-46): el rediseño eliminó ambos sitios (la
      // tipografía w800 ni siquiera existe en Barlow: era el
      // error E-tipografía de la adjudicación HOME); la
      // excepción queda en CERO.
      // Re-fijado en la integración 1.38: la restauración de
      // la principal (diseño 1.36, decisión de Jc 2026-11-20)
      // devuelve los dos sitios de composición con su w800
      // por copyWith; la excepción vuelve al conteo exacto
      // de 2 y w900 sigue prohibido en todas partes.
      var w800Home = 0;
      // Excepción NOMBRADA por sitio (1.45, Acciones
      // rápidas variante A aprobada por Jc): el héroe
      // «COBRAR MES» de la hoja de acciones de buscar.dart
      // lleva w800 en su etiqueta y en su importe — la
      // misma composición de botón héroe que la principal
      // protege en home.dart. Conteo exacto de 2; un
      // tercer w800 en buscar.dart rompería el censo y
      // el w900 sigue prohibido también ahí.
      var w800Buscar = 0;
      for (final f in _dartLib()) {
        if (excepciones.contains(f.path)) continue;
        final t = f.readAsStringSync();
        if (f.path == 'lib/ui/home.dart') {
          w800Home = RegExp(r'FontWeight\.w800').allMatches(t).length;
          expect(t.contains('FontWeight.w900'), isFalse,
              reason: '${f.path} pide w900');
          continue;
        }
        if (f.path == 'lib/ui/buscar.dart') {
          w800Buscar = RegExp(r'FontWeight\.w800').allMatches(t).length;
          expect(t.contains('FontWeight.w900'), isFalse,
              reason: '${f.path} pide w900');
          continue;
        }
        expect(t.contains('FontWeight.w800'), isFalse,
            reason: '${f.path} pide w800');
        expect(t.contains('FontWeight.w900'), isFalse,
            reason: '${f.path} pide w900');
      }
      // Re-fijado en E1-G3 contra la 1.39: la principal
      // nueva suma dos sitios más de cifra protagonista
      // con w800 por copyWith (4 en total en home.dart);
      // fuera de home.dart y de la excepción de póster no
      // hay ningún w800 y el w900 sigue prohibido en todas
      // partes — eso es lo que el censo protege.
      // Re-fijado en INT-E3 citando E3-G (dirección G-A):
      // la reorganización de la principal pinta sus
      // cifras protagonistas con w800 por copyWith en 5
      // sitios nombrados de home.dart — el conteo total
      // del bloque ACCIÓN, los conteos de la rejilla del
      // Buzón y de la bandeja, la cifra «Cobrado hoy» de
      // la banda DINERO y la cifra de la fila mini del
      // mes —; un sexto w800 en la principal rompería
      // el censo.
      // Re-fijado en la integración 1.41 citando la
      // pieza 8: la cifra de «Pagaron el mes» del
      // entrenador lleva el mismo w800 por copyWith que
      // las demás cifras protagonistas — 6 sitios
      // exactos; un séptimo rompería el censo.
      expect(w800Home, 6,
          reason: 'la excepción de home.dart son sus 6 sitios '
              'de cifra protagonista: los 5 de la principal '
              'G-A (INT-E3) más la cifra de «Pagaron el mes» '
              'del entrenador (1.41, pieza 8); un séptimo '
              'w800 en la principal rompería el censo');
      expect(w800Buscar, 2,
          reason: 'la excepción de buscar.dart son los 2 '
              'sitios del héroe «COBRAR MES» de Acciones '
              'rápidas A (1.45): su etiqueta y su importe; '
              'un tercer w800 ahí rompería el censo');
    });

    test('el 600 de Barlow tiene uso declarado: pinDigitos', () {
      expect(AppTexto.pinDigitos.fontFamily, AppTexto.familiaDisplay);
      expect(AppTexto.pinDigitos.fontWeight, FontWeight.w600);
    });
  });

  group('136-316 · frontera de familias en el tema', () {
    test('el tema fija la familia de cuerpo y su red de '
        'rescate (ADJ-TIPO-02)', () {
      // El SDK no expone getter de fontFamilyFallback en
      // ThemeData: el sello es sobre la declaración.
      // 1.40 (ADJ-TIPO-02): el tema FIJA fontFamily en la
      // familia de cuerpo y la red de rescate del cuerpo
      // es [Barlow, Roboto] — Condensed ya NO rescata el
      // cuerpo (era la mezcla de familias en una línea).
      final fuente = _fuente('lib/ui/diseno.dart');
      expect(fuente, contains('fontFamily: AppTexto.familiaCuerpo'));
      expect(fuente, contains('fontFamilyFallback: const ['));
      expect(
          fuente,
          contains('AppTexto.familiaCuerpo,\n'
              '        AppTexto.familiaRespaldo,'));
      expect(AppTema.sol(), isNotNull);
      // La frontera sigue declarada: Condensed existe
      // como familia de marca para las cifras grandes.
      expect(AppTexto.familiaDisplay, 'Barlow Condensed');
      expect(AppTexto.familiaCuerpo, 'Barlow');
    });

    test('todos los roles de AppTexto declaran su red de '
        'rescate por glifo', () {
      for (final rol in [
        AppTexto.display,
        AppTexto.displayPequeno,
        AppTexto.tituloPagina,
        AppTexto.metrica,
        AppTexto.pinDigitos,
        AppTexto.titulo,
        AppTexto.subtitulo,
        AppTexto.cuerpo,
        AppTexto.secundario,
        AppTexto.etiqueta,
        AppTexto.metadato,
        AppTexto.minuscula,
        AppTexto.cifraFila,
        AppTexto.cabeceraSeccion,
        AppTexto.cabeceraPanel,
      ]) {
        expect(rol.fontFamilyFallback,
            contains(AppTexto.familiaRespaldo),
            reason: 'rol sin fallback declarado: $rol');
      }
    });

    test('censo: ninguna familia literal fuera de diseno.dart', () {
      for (final f in _dartLib()) {
        if (f.path == 'lib/ui/diseno.dart') continue;
        expect(f.readAsStringSync().contains('fontFamily:'), isFalse,
            reason: '${f.path} pide una familia fuera de la '
                'declaración (136-311/316)');
      }
    });

    test('el mono del editor sale del rol declarado (136-311)', () {
      expect(AppTexto.codigo.fontFamily, AppTexto.familiaCodigo);
      expect(_fuente('lib/ui/gympedia_editor.dart'),
          contains('AppTexto.codigo'));
    });
  });

  group('136-318 · higiene de composición', () {
    test('fmtMontoConMoneda une cifra y moneda con espacio duro', () {
      final s = fmtMontoConMoneda(1400, 'CUP');
      expect(s, '1.400\u00A0CUP');
      expect(s.contains('\u00A0'), isTrue);
      expect(s.contains(' CUP'), isFalse,
          reason: 'sin espacio ordinario entre cifra y moneda');
    });

    test('los roles display respetan la línea natural de Barlow (1,20)',
        () {
      expect(AppTexto.display.height, greaterThanOrEqualTo(1.2));
      expect(AppTexto.displayPequeno.height,
          greaterThanOrEqualTo(1.2));
    });

    test('el héroe de Por cobrar compone con la compañera (136-309)',
        () {
      expect(_fuente('lib/ui/por_cobrar.dart'),
          contains('fmtMontoConMoneda'));
    });
  });

  group('136-317 · letra grande ×1,45: el dato no se elide', () {
    testWidgets('FilaLibro a ×1,45: el monto completo está en el árbol',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
                textScaler: TextScaler.linear(1.45)),
            child: FilaLibro(
                concepto: 'Cuota mensual', monto: '123456 CUP'),
          ),
        ),
      ));
      expect(find.text('123456 CUP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'la imagen de nómina aísla el TextScaler del sistema (136-307-6)',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
                textScaler: TextScaler.linear(1.45)),
            child: ImagenCierreNomina(
              mesEtiqueta: 'Octubre de 2026',
              filas: [],
              generadoEtiqueta: 'Generada hoy',
            ),
          ),
        ),
      ));
      // 1.37 CAMPO-G7 (re-fijado): el ancla ya no es el
      // wordmark en texto (va dentro del logo completo)
      // sino el título del cierre, dentro del mismo
      // lienzo aislado.
      final ctx = tester.element(find.text('CIERRE DE NÓMINA'));
      expect(MediaQuery.textScalerOf(ctx), TextScaler.noScaling,
          reason: 'la imagen de WhatsApp se compone igual en '
              'cualquier teléfono');
    });

    test('censo de sitios 136-307/308: sin elipsis en el dato', () {
      final admin = _fuente('lib/ui/admin.dart');
      expect(admin.contains('overflow: TextOverflow.ellipsis),\n          const SizedBox(height: 2),\n          Text(etiqueta'),
          isFalse);
      expect(_fuente('lib/ui/componentes.dart'),
          contains('dato de decisión: no se elide'),
          reason: 'SelectorIron: el valor elegido crece a 2 '
              'líneas (136-307-4)');
      expect(_fuente('lib/ui/suplementos.dart'),
          contains('_precioTexto(context, maxLines: 2)'),
          reason: 'la rejilla no se come el equivalente en '
              'CUP (136-308)');
      expect(_fuente('lib/ui/listas.dart'),
          contains('labelStyle: AppTexto.subtitulo'),
          reason: 'las pestañas de Listas fijan su etiqueta '
              'a la escala (136-307-3)');
    });
  });
}
