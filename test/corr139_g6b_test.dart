/// corr139-g6b — Relevo de dos correcciones adjudicadas
/// «procede» en el módulo G6 que quedaron fuera de la lista
/// numerada del consolidado (ítems huérfanos de corr139-g6):
/// G6-03 (rótulo y confirmación fieles del candado) y G6-09
/// (PINs masivos en claro). Detalle en
/// g06_acceso_candado/ADJUDICACION_G6.md, secciones G6-03 y
/// G6-09 y lista final nº 3 y nº 8.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/perfil.dart';
import 'package:ironbody_gym/ui/control_acceso.dart';
import 'package:ironbody_gym/ui/panel_candado.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('G6-03 · tituloFilaCandado: rótulo fiel', () {
    test('alcance app con «ambas» ya no se rotula Clientes', () {
      expect(
          tituloFilaCandado({'alcance': 'app', 'app': 'ambas'}, const {}),
          'App: ambas',
          reason: 'un candado de ambas apps no es «App: Clientes»');
      expect(
          tituloFilaCandado(
              {'alcance': 'app', 'app': 'gestion'}, const {}),
          'App: Gestión');
      expect(
          tituloFilaCandado(
              {'alcance': 'app', 'app': 'clientes'}, const {}),
          'App: Clientes');
    });

    test('el resto de alcances conserva su rótulo', () {
      expect(tituloFilaCandado({'alcance': 'global'}, const {}),
          'Todos · ambas apps');
      expect(
          tituloFilaCandado(
              {'alcance': 'rol', 'objetivo': 'entrenador'}, const {}),
          'Rol: entrenador');
      expect(
          tituloFilaCandado({'alcance': 'persona', 'objetivo': '42'},
              const {'42': 'Ana'}),
          'Persona: Ana');
    });
  });

  group('G6-03 · objetivoTxtCandado: confirmación fiel', () {
    test('alcance app: nombra la app, jamás «la persona null»', () {
      expect(
          objetivoTxtCandado(
              alcance: 'app',
              rol: 'entrenador',
              appEfectiva: 'ambas',
              personaNombre: null,
              objetivo: null),
          'ambas apps');
      expect(
          objetivoTxtCandado(
              alcance: 'app',
              rol: 'entrenador',
              appEfectiva: 'gestion',
              personaNombre: null,
              objetivo: null),
          'la app Gestión');
      expect(
          objetivoTxtCandado(
              alcance: 'app',
              rol: 'entrenador',
              appEfectiva: 'clientes',
              personaNombre: null,
              objetivo: null),
          'la app Clientes');
    });

    test('una selección vieja no se anuncia fuera de «persona»', () {
      // _personaElegida residual de un uso anterior del
      // formulario: con alcance «app» la confirmación no
      // puede nombrar a esa persona como objetivo.
      final txt = objetivoTxtCandado(
          alcance: 'app',
          rol: 'entrenador',
          appEfectiva: 'clientes',
          personaNombre: null, // _crearReal solo lo pasa en «persona»
          objetivo: null);
      expect(txt, isNot(contains('null')));
    });

    test('persona y demás alcances conservan su texto', () {
      expect(
          objetivoTxtCandado(
              alcance: 'persona',
              rol: 'entrenador',
              appEfectiva: 'clientes',
              personaNombre: 'Ana',
              objetivo: '42'),
          'Ana');
      expect(
          objetivoTxtCandado(
              alcance: 'persona',
              rol: 'entrenador',
              appEfectiva: 'gestion',
              personaNombre: null,
              objetivo: '123'),
          'la persona 123');
      expect(
          objetivoTxtCandado(
              alcance: 'global',
              rol: 'entrenador',
              appEfectiva: 'ambas',
              personaNombre: null,
              objetivo: null),
          'todas las cuentas');
      expect(
          objetivoTxtCandado(
              alcance: 'rol',
              rol: 'cliente',
              appEfectiva: 'clientes',
              personaNombre: null,
              objetivo: null),
          'el rol cliente');
    });

    test('contrato de fuente: la elegida se limpia al '
        'cambiar de tipo o pasar a manual', () {
      final s = File('lib/ui/panel_candado.dart').readAsStringSync();
      expect('_personaElegida = null;'.allMatches(s).length,
          greaterThanOrEqualTo(2),
          reason: 'limpieza en alCambiar de _personaTipo y '
              'en el paso a id manual');
      expect(s, contains('objetivoTxtCandado('));
      expect(s, contains('tituloFilaCandado(f, _nombresPersonas)'));
    });
  });

  group('G6-09 · pinsGeneradosMasivos', () {
    test('solo los generados con PIN real entran al conjunto', () {
      final pins = pinsGeneradosMasivos([
        {'ok': true, 'pin_temporal': '1234', 'cliente_id': 1},
        {'ok': true, 'pin_temporal': '5678', 'cliente_id': 2},
        {'ok': false, 'omitido': true, 'cliente_id': 3},
        {'ok': false, 'error': 'boom', 'cliente_id': 4},
        {'ok': true, 'pin_temporal': null, 'cliente_id': 5},
      ]);
      expect(pins, {'1234', '5678'});
    });

    test('sin generados: conjunto vacío (nada que limpiar)', () {
      expect(pinsGeneradosMasivos(const []), isEmpty);
    });
  });

  group('G6-09 · limpieza del portapapeles al cerrar', () {
    String? portapapeles;

    setUp(() {
      portapapeles = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (call) async {
        if (call.method == 'Clipboard.setData') {
          portapapeles = (call.arguments as Map)['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': portapapeles};
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('un PIN del lote copiado se borra al cerrar; '
        'otro texto no se toca', (tester) async {
      portapapeles = '1234';
      await limpiarPinsDelPortapapeles({'1234', '5678'});
      expect(portapapeles, '',
          reason: 'el PIN copiado no sobrevive al cierre');

      portapapeles = 'nota del dueño';
      await limpiarPinsDelPortapapeles({'1234', '5678'});
      expect(portapapeles, 'nota del dueño',
          reason: 'lo copiado después por el usuario no se toca');

      portapapeles = '9999';
      await limpiarPinsDelPortapapeles(const {});
      expect(portapapeles, '9999',
          reason: 'sin PINs del lote no hay lectura ni limpieza');
    });

    test('contrato de fuente: el diálogo masivo gana las '
        'cuatro protecciones del modal individual', () {
      final s = File('lib/ui/control_acceso.dart').readAsStringSync();
      final dialogo = s.substring(
          s.indexOf('class DialogoResultadosMasivos'),
          s.indexOf('class AuditoriaAccesosScreen'));
      expect(dialogo, contains('PerfilService.ventanaSegura(true)'),
          reason: 'ventana segura al abrir');
      expect(dialogo, contains('PerfilService.ventanaSegura(false)'),
          reason: 'ventana segura se libera al cerrar (dispose)');
      expect(dialogo, contains('limpiarPinsDelPortapapeles'),
          reason: 'limpieza del portapapeles al cerrar');
      expect(dialogo, contains("mostrarSnack(ctx, 'PIN copiado')"),
          reason: 'snack al copiar, como el modal individual');
      expect(dialogo, contains('final ok = await launchUrl('),
          reason: 'el bool de launchUrl se comprueba');
      expect(dialogo, contains('No se pudo abrir WhatsApp'),
          reason: 'aviso si WhatsApp no abre');
      // El resumen real del nº42 sigue encabezando el diálogo.
      expect(dialogo, contains('textoResumenMasivo(resultados)'));
    });
  });

  group('G6-09 · ventana segura del diálogo (ciclo de vida)', () {
    String? portapapeles;

    setUp(() {
      PerfilService.reiniciarVentanaSeguraParaTest();
      portapapeles = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (call) async {
        if (call.method == 'Clipboard.setData') {
          portapapeles = (call.arguments as Map)['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': portapapeles};
        }
        return null;
      });
    });

    tearDown(() {
      PerfilService.reiniciarVentanaSeguraParaTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('abrir suma una referencia y cerrar la libera '
        'y limpia el PIN copiado', (tester) async {
      var cerro = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => DialogoResultadosMasivos(
                resultados: const [
                  {
                    'ok': true,
                    'pin_temporal': '1234',
                    'cliente_id': 1,
                    'nombre': 'Ana',
                    'telefono': '58112233',
                  },
                ],
                alCerrar: () => cerro = true,
              ),
            ),
            child: const Text('abrir'),
          ),
        )),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      expect(PerfilService.ventanaSeguraRefsParaTest, 1,
          reason: 'el diálogo pide la ventana segura al nacer');
      expect(find.text('PINs generados'), findsOneWidget,
          reason: 'el encabezado del nº42 sigue en su sitio');
      // El dueño copia el PIN desde el propio diálogo.
      await tester.tap(find.byTooltip('Copiar PIN'));
      await tester.pumpAndSettle();
      expect(portapapeles, '1234');
      expect(find.text('PIN copiado'), findsOneWidget,
          reason: 'snack «PIN copiado» al copiar');
      await tester.tap(find.text('Ya los envié (Cerrar)'));
      await tester.pumpAndSettle();
      expect(cerro, isTrue);
      expect(PerfilService.ventanaSeguraRefsParaTest, 0,
          reason: 'el dispose libera la ventana segura');
      expect(portapapeles, '',
          reason: 'el PIN copiado no queda en el portapapeles '
              'tras cerrar');
    });
  });
}
