/// Gestión 1.30 · Oleada 8 (§9.2 + §13): literales a tokens,
/// residuo *Texto, D-19 y errores amables (17 sitios + GEN-09).
///
/// Contrato que se fija:
/// · `mensajeErrorAmable`: la tabla del plan, texto exacto —
///   timeout (con y sin enTimeout), red, Postgrest P0001 (su
///   mensaje, que ya nace en español) frente a otro código,
///   StateError/Exception de negocio curado (fila GEN-09: pasa
///   sin el prefijo técnico) frente a resto técnico, y error
///   desconocido. La salida NUNCA contiene «Exception» ni
///   «Future not completed».
/// · Fuente: en los 18 archivos del alcance (17 sitios + los
///   11 de GEN-09), ningún snack/aviso interpola la excepción
///   cruda; cada sitio pasa por mensajeErrorAmable y deja el
///   crudo en AppLog.
/// · D-19 (nominal): MontoAnimado enseña el valor final en el
///   primer montaje, cuenta hacia el nuevo valor al cambiar
///   montado y pinta con cifras tabulares.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ironbody_gym/errores_sync.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Oleada 8 · mensajeErrorAmable (tabla §9.2 + GEN-09)', () {
    test('timeout sin enTimeout: texto de la tabla', () {
      expect(mensajeErrorAmable(TimeoutException('Future not completed')),
          'Sin respuesta del servidor. Inténtalo de nuevo.');
    });

    test('timeout con enTimeout: manda el texto del llamador', () {
      expect(
          mensajeErrorAmable(TimeoutException('x'),
              enTimeout:
                  'Sin respuesta del servidor; se muestran los datos de tu teléfono'),
          'Sin respuesta del servidor; se muestran los datos de tu teléfono');
    });

    test('red: SocketException y ClientException', () {
      expect(mensajeErrorAmable(const SocketException('Failed host lookup: api.ejemplo.cu')),
          'Sin conexión a internet. Revisa tus datos o el Wi-Fi.');
      expect(mensajeErrorAmable(http.ClientException('Connection closed')),
          'Sin conexión a internet. Revisa tus datos o el Wi-Fi.');
    });

    test('Postgrest P0001: su mensaje pasa tal cual (nace en español)', () {
      expect(
          mensajeErrorAmable(const PostgrestException(
              message: 'El cliente ya tiene un pago hoy', code: 'P0001')),
          'El cliente ya tiene un pago hoy');
    });

    test('Postgrest con otro código: el servidor no aceptó', () {
      expect(
          mensajeErrorAmable(const PostgrestException(
              message: 'permission denied for table x', code: '42501')),
          'El servidor no aceptó la operación. Inténtalo de nuevo.');
    });

    test('GEN-09: StateError de negocio curado pasa sin prefijo', () {
      expect(
          mensajeErrorAmable(StateError(
              'La nómina de octubre ya está liquidada: no se puede anular este adelanto.')),
          'La nómina de octubre ya está liquidada: no se puede anular este adelanto.');
    });

    test('GEN-09: Exception de negocio curado pasa sin «Exception: »', () {
      expect(mensajeErrorAmable(Exception('Solo el dueño puede liquidar entregas de efectivo')),
          'Solo el dueño puede liquidar entregas de efectivo');
      expect(mensajeErrorAmable(Exception('Para rechazar, escribe el motivo')),
          'Para rechazar, escribe el motivo');
    });

    test('StateError técnico o vacío: cae al genérico', () {
      expect(mensajeErrorAmable(StateError('')),
          'Algo salió mal. Inténtalo de nuevo.');
      expect(
          mensajeErrorAmable(
              StateError('Null check operator used on a null value')),
          'Algo salió mal. Inténtalo de nuevo.');
    });

    test('Exception con resto técnico: cae al genérico', () {
      expect(mensajeErrorAmable(Exception('sqflite: database is locked')),
          'Algo salió mal. Inténtalo de nuevo.');
    });

    test('la red manda sobre el envoltorio: un resto de transporte '
        'envuelto en Exception se lee como red', () {
      expect(
          mensajeErrorAmable(
              Exception('ClientException: Connection closed before full header')),
          'Sin conexión a internet. Revisa tus datos o el Wi-Fi.');
    });

    test('error desconocido: genérico de la tabla', () {
      expect(mensajeErrorAmable(ArgumentError('fuera de rango')),
          'Algo salió mal. Inténtalo de nuevo.');
      expect(mensajeErrorAmable(Object()), 'Algo salió mal. Inténtalo de nuevo.');
    });

    test('garantía: la salida nunca trae restos técnicos', () {
      final errores = <Object>[
        TimeoutException('Future not completed after 0:00:12.000000'),
        const SocketException('OS Error: Network is unreachable, errno = 101'),
        const PostgrestException(message: 'stack trace interno', code: 'XX000'),
        StateError(''),
        Exception('Null check operator used on a null value'),
        const FormatException('Unexpected character at 1:5'),
      ];
      for (final e in errores) {
        final t = mensajeErrorAmable(e);
        expect(t.contains('Exception'), isFalse, reason: 'fuga en: $t');
        expect(t.contains('Future not completed'), isFalse, reason: 'fuga en: $t');
        expect(t.contains('errno'), isFalse, reason: 'fuga en: $t');
      }
    });
  });

  group('Oleada 8 · fuente: el alcance no interpola la excepción cruda', () {
    const archivos = [
      'lib/ui/ficha.dart',
      'lib/ui/ficha_acceso.dart',
      'lib/ui/ficha_acceso_app.dart',
      'lib/ui/home.dart',
      'lib/ui/hub_turnos.dart',
      'lib/ui/servicios.dart',
      'lib/ui/detalle_suplemento.dart',
      'lib/ui/venta_suplemento_inscripcion.dart',
      'lib/ui/arqueo.dart',
      'lib/ui/panel_resto_caja.dart',
      'lib/ui/dialogo_gasto.dart',
      'lib/ui/conciliacion.dart',
      'lib/ui/inscribir.dart',
      'lib/ui/nomina.dart',
      'lib/ui/mi_nomina.dart',
      'lib/ui/incidencias/detalle_incidencia.dart',
      'lib/ui/incidencias_sync.dart',
      'lib/ui/solicitudes_adelanto.dart',
    ];
    // Interpolación cruda de la variable del catch en una línea
    // de snack/aviso: «: $e'», «: $err'», «'$e'», «'$err'» o la
    // forma con llaves de la variable sola.
    final crudo = RegExp(r": \$(e|err)'|'\$(e|err)'|:\s*\$\{(e|err)\}");

    for (final ruta in archivos) {
      test('$ruta: ningún snack interpola \$e/\$err crudo', () {
        final lineas = File(ruta).readAsLinesSync();
        for (var i = 0; i < lineas.length; i++) {
          final l = lineas[i];
          final esSnack = l.contains('mostrarSnack(') ||
              l.contains("_snack('") ||
              l.contains("_aviso('") ||
              l.contains('_errorGuardado');
          if (!esSnack) continue;
          if (l.contains('mensajeErrorAmable') || l.contains('AppLog')) continue;
          expect(crudo.hasMatch(l), isFalse,
              reason: '$ruta:${i + 1}: $l');
        }
      });
    }

    test('los 28 sitios del alcance pasan por mensajeErrorAmable y AppLog', () {
      var usosAyudante = 0;
      var usosLog = 0;
      for (final ruta in archivos) {
        final s = File(ruta).readAsStringSync();
        usosAyudante += 'mensajeErrorAmable('.allMatches(s).length;
        usosLog += 'AppLog.error('.allMatches(s).length;
      }
      // 28 sitios: cada uno llama al ayudante una vez y registra
      // el crudo una vez. (AppLog.error puede aparecer además en
      // usos previos del archivo: por eso la cota es >=.)
      expect(usosAyudante, greaterThanOrEqualTo(28),
          reason: 'ayudante: $usosAyudante');
      expect(usosLog, greaterThanOrEqualTo(28), reason: 'log: $usosLog');
    });
  });

  group('Oleada 8 · fuente: literales a tokens (ítems 8 y 9)', () {
    // Recorre lib/ y cuenta renglones por archivo.
    Map<String, int> contar(RegExp re, {Set<String> excluir = const {}}) {
      final out = <String, int>{};
      for (final e in Directory('lib').listSync(recursive: true)) {
        if (e is! File || !e.path.endsWith('.dart')) continue;
        if (excluir.contains(e.path)) continue;
        final n = e
            .readAsLinesSync()
            .where((l) => re.hasMatch(l))
            .length;
        if (n > 0) out[e.path] = n;
      }
      return out;
    }

    test('Color(0x: solo quedan las excepciones declaradas', () {
      // diseno.dart es la casa de los tokens: se excluye.
      // Excepciones: cierre_nomina_imagen (la imagen de nomina
      // que se comparte) y vista_previa_cliente (declaradas en
      // la 1.29), componentes (definicion de colorSignificadoChip
      // + fabricas de badge, excepcion de la 1.29) y suplementos
      // (gradiente decorativo de la foto generica, excepcion
      // declarada en esta oleada).
      // 1.30 D1 (COMP-A): las fábricas de IconoModuloBadge
      // migran sus 5 literales a tokens de valor exacto
      // (naranjaTextoOscuro, bannerEnviandoB, exito y los
      // nuevos exitoIconoOscuro/Claro): en componentes solo
      // quedan los 6 de colorSignificadoChip, la excepción
      // real fijada por el test de contraste.
      final conteo = contar(RegExp(r'Color\(0x'),
          excluir: {'lib/ui/diseno.dart'});
      // 1.32 (E5): cierre_nomina_imagen pasa a 11 — la
      // Pieza 2 de la Fase 3 (pie único de tarjetas-imagen,
      // 9b0d955) añadió un Divider con el MISMO literal de
      // divisor que el archivo ya usaba dos veces
      // (0xFF333338, lienzo oscuro fijo de la imagen que se
      // comparte): es la excepción declarada de siempre,
      // un uso más, no un literal de tema nuevo.
      // 1.36 (S1-TEMA): componentes 6→2 (la tabla de chips
      // migró a AppColores, 136-269; quedan el fondo de
      // profundidad y un gris de gráfico) y
      // vista_previa_cliente 9→0 (el semáforo consume
      // tokens, 136-263). cierre_nomina_imagen 11→8 y la
      // salida de suplementos ya venían desviados en la
      // base 0bba410 (deriva previa, no de este carril:
      // ningún literal de esos archivos se tocó aquí).
      // E1-G3 (reconciliación contra la 1.39): cierre baja
      // 8→6 (dos literales migraron a constantes del propio
      // lienzo) y entran dos superficies de lienzo fijo que
      // nacieron después del último censo: tarjetas_wa (el
      // póster de WhatsApp, diseño aprobado por Jc: no es
      // texto de la UI temática, misma doctrina que
      // cierre_nomina_imagen) y vista_previa_cliente (1:
      // el surface de la app de Clientes SIMULADA dentro
      // de Gestión, paleta fija de la otra app).
      expect(conteo, {
        'lib/ui/cierre_nomina_imagen.dart': 6,
        'lib/ui/componentes.dart': 2,
        'lib/ui/tarjetas_wa.dart': 10,
        'lib/ui/vista_previa_cliente.dart': 1,
      });
    });

    test('fontSize literal: solo las excepciones declaradas', () {
      // Fuera: diseno.dart (las definiciones de AppTexto) y
      // cierre_nomina_imagen (excepcion declarada). Dentro,
      // excepciones de esta oleada con su motivo en el informe:
      // 19 de la vista previa de Comunidad, 12.5/11.5 de fotos
      // de progreso, 16 del candado y del cierre de mes, 21 del
      // numero de tarjeta y 11 del detalle tecnico T20.
      final conteo = contar(RegExp(r'fontSize:\s*[0-9]'),
          excluir: {'lib/ui/diseno.dart', 'lib/ui/cierre_nomina_imagen.dart'});
      // 1.32 (Oleada 2 F1): transferencia.dart sale del
      // inventario — su pantalla (la del literal de 21 del
      // número de tarjeta) se retiró sin llamadores y quedan
      // solo funciones puras. Entra marco.dart: 2 (el reloj
      // del Pulso a 10 px, de la Oleada 1): la excepción no
      // se declaró entonces y el test ya venía rojo en la
      // base fb34e6f — se declara ahora, verificado.
      // 1.32 (integración, RD-10): la excepción de
      // marco.dart se RETIRA — las dos cifras a 10 px (las
      // insignias de urgencias) pasaron al token
      // AppTexto.minuscula (11, el mínimo de la escala) y
      // el archivo ya no tiene literales fontSize: cumple
      // sin excepción, que es lo que este pin protege.
      // 1.36 (S1-TEMA): el mapa se reconcilia con el censo
      // real de la base 0bba410 — arranque_marca,
      // ficha_secciones y home ya traían su literal en la
      // base (deriva previa al carril, verificada con
      // git diff: este carril no añadió ningún fontSize
      // literal) y tarjeta_imagen suma 4.
      // 1.36 (campo de Jc, 2026-11-18): arranque_marca SALE
      // del mapa — su único literal (el 44 del wordmark en
      // texto) desaparece: la marca de arranque pasa a ser
      // el logo del gym, sin texto de wordmark propio.
      // E1-G3 (reconciliación contra la 1.39): SALEN
      // ficha_secciones, fotos_progreso_nube_ficha,
      // capa_candado y cierre_mes (migraron a tokens, a
      // cero). home 1→2 (la cifra héroe de 36 y el título
      // de 21 de la principal nueva, tamaños display fuera
      // de la escala). ENTRAN main (1: el detalle de la
      // pantalla de fallo de conexión inicial, que pinta
      // antes de que exista el tema), tarjetas_wa (27: el
      // lienzo fijo del póster) y vista_previa_cliente (1:
      // el subtítulo de la vista simulada de la otra app).
      // 1.41 (integración, pieza 8): home 2→3 — la fila
      // «Pagaron el mes» del entrenador (veredicto de campo
      // de Jc 2026-11-30) pinta su cifra protagonista con
      // la MISMA composición que la cifra héroe de
      // «Cobrado hoy» (display + 36 + w800): es el tercer
      // sitio declarado, ni uno más.
      expect(conteo, {
        'lib/main.dart': 1,
        // 1.45 (Acciones rápidas A): entra buscar con 2 —
        // el héroe «COBRAR MES» de la hoja de acciones es
        // una composición a medida aprobada (título 16 w800
        // y subtítulo 12.5 sobre la pastilla de marca), con
        // tamaños fuera de la escala de tokens, la misma
        // naturaleza que las excepciones del póster.
        'lib/ui/buscar.dart': 2,
        'lib/ui/home.dart': 3,
        'lib/ui/panel_comunidad.dart': 1,
        'lib/ui/tarjetas_wa.dart': 27,
        'lib/ui/vista_previa_cliente.dart': 1,
        // 1.32 (E5): entra tarjeta_imagen con 3 — el pie
        // compartido de las tarjetas-imagen (Fase 3,
        // Pieza 2, 9b0d955) pinta su microtexto (11/10.5/11)
        // sobre el lienzo fijo de la imagen que se comparte,
        // la misma naturaleza que la excepción de
        // vista_previa_cliente; no es texto de la UI temática.
        'lib/ui/tarjeta_imagen.dart': 4,
      });
    });

    test('los tokens nacidos en la oleada existen en diseno.dart', () {
      final d = File('lib/ui/diseno.dart').readAsStringSync();
      for (final t in [
        'whatsapp', 'casaFondo', 'casaIcono', 'casaTexto',
        'doradoPlus', 'comprobanteFondo', 'avisoPanelFondoClaro',
        'avisoPanelFondoOscuro', 'avisoPanelBordeOscuro',
        'sobreNaranjaOscuro', 'errorIconoOscuro', 'azulAguaOscuro',
        'azulAguaClaro', 'resaltadoBusqueda',
      ]) {
        expect(d.contains('static const $t = '), isTrue, reason: t);
      }
    });

    test('residuo *Texto: ningun texto se colorea con el brillante '
        'en los 5 archivos del inventario', () {
      // El brillante es color de relleno o grafico (icono,
      // tinte, borde): como color de TEXTO manda el rol *Texto.
      // Se mira la ventana de cada TextStyle/copyWith por si su
      // color es un brillante directo.
      final brillante =
          RegExp(r'color:\s*AppColores\.(exito|error|alerta|info|naranja|dorado)\b');
      for (final ruta in [
        'lib/ui/ayuda.dart',
        'lib/ui/campana_wa.dart',
        'lib/ui/plantillas_mensaje.dart',
        'lib/ui/capa_candado.dart',
        'lib/ui/editor_foto.dart',
      ]) {
        final s = File(ruta).readAsStringSync();
        for (final marca in ['TextStyle(', '.copyWith(']) {
          var i = 0;
          while (true) {
            final j = s.indexOf(marca, i);
            if (j < 0) break;
            final ventana =
                s.substring(j, j + 160 > s.length ? s.length : j + 160);
            expect(brillante.hasMatch(ventana), isFalse,
                reason: '$ruta: texto con brillante: $ventana');
            i = j + marca.length;
          }
        }
      }
    });
  });

  group('D-19 · totales animados (MontoAnimado)', () {
    Widget envolver(double v) => MaterialApp(
          home: Scaffold(
            body: MontoAnimado(
              valor: v,
              formato: (x) => '${x.round()} CUP',
            ),
          ),
        );

    testWidgets('primer montaje: el valor final, sin cifra a medias',
        (tester) async {
      await tester.pumpWidget(envolver(1500));
      expect(find.text('1500 CUP'), findsOneWidget);
    });

    testWidgets('al cambiar montado, cuenta hasta el nuevo valor',
        (tester) async {
      await tester.pumpWidget(envolver(0));
      expect(find.text('0 CUP'), findsOneWidget);
      await tester.pumpWidget(envolver(1000));
      await tester.pump(const Duration(milliseconds: 150));
      // A mitad de los 300 ms aún no ha llegado al destino.
      expect(find.text('1000 CUP'), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1000 CUP'), findsOneWidget);
    });

    testWidgets('las cifras son tabulares (el ancho no baila)',
        (tester) async {
      await tester.pumpWidget(envolver(250));
      final texto = tester.widget<Text>(find.byType(Text));
      expect(
          texto.style?.fontFeatures,
          contains(const FontFeature.tabularFigures()));
    });
  });
}
