/// 1.35 (UI-22 + M-6 + CAMPO-4): la cabecera fina.
///
/// Contrato original de UI-22: al bajar, la identidad se
/// pliega y la señal de sync NUNCA se oculta. M-6 y el
/// campo nº 4 re-contratan la forma: la cabecera es UNA
/// fila (~56 dp) — avatar con el nombre dentro de su
/// toque, lupa, icono de estado de sync junto a la lupa
/// y Modo Sol — sin chip de rol suelto y sin la fila
/// entera de la píldora a lo ancho (que medía ~48 dp en
/// cada pantalla, para siempre: ese es ahora el ahorro,
/// no el plegado). Al bajar, el nombre se recoge y quedan
/// el avatar y los iconos; al volver arriba, regresa.
///
/// 1.49.1 (campo de Jc, 2026-12-12): la forma se
/// re-contrata OTRA vez. La palabra de sync que P-GES-12
/// metió en la fila en la 1.48 costaba ~118 dp rígidos
/// en su estado ancho («Falló la sincronización») y se
/// los cobraba a la identidad: el avatar/menú colapsaba
/// a ancho cero. La fila vuelve a ser SOLO iconos (la
/// palabra vive en el tooltip y, en los estados
/// persistentes, en la banda bajo la cabecera —
/// BandaSyncCabecera). El contrato de ESTE archivo se
/// mide por tanto en un estado SIN banda («al día»,
/// inyectado): la fila fina de ~56 dp sigue siendo el
/// coste permanente; la banda es condicional y su
/// contrato vive en cabecera_1491_banda_sync_test.dart.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:ironbody_gym/sync.dart';
import 'package:ironbody_gym/ui/marco.dart';

/// El estado «al día» inyectado: sin banda, la cabecera
/// enseña su coste permanente (la fila fina de M-6).
SyncStatus _alDia() => SyncStatus(
      enLinea: true,
      hayNovedades: false,
      lastOk: DateTime(2026, 12, 12, 8, 0),
      ultimoSincronizado: DateTime(2026, 12, 12, 8, 0),
    );

Future<double> _alto(WidgetTester t, bool plegada) async {
  final ctl = StreamController<SyncStatus>.broadcast();
  addTearDown(ctl.close);
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      // Como en la cáscara real: la cabecera es hija de
      // una Column (alto el de su contenido, no el de la
      // pantalla).
      body: Column(
        children: [
          CabeceraMarco(
            rol: 'Dueño',
            nombre: 'Julio César Pérez Ramírez',
            onSyncTap: () {},
            onLupa: () {},
            onAccionPerfil: (_) {},
            plegada: plegada,
            flujoSync: ctl.stream,
            estadoSyncInicial: _alDia(),
          ),
        ],
      ),
    ),
  ));
  await t.pumpAndSettle();
  return t.getSize(find.byType(CabeceraMarco)).height;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    try {
      await Supabase.initialize(url: 'http://127.0.0.1:9', anonKey: 'x');
    } catch (_) {}
  });

  testWidgets(
      'plena: nombre junto al avatar, icono de '
      'sync, lupa y perfil; UNA fila fina', (t) async {
    final alto = await _alto(t, false);
    expect(find.byKey(const ValueKey('cabecera-nombre-pleno')), findsOneWidget);
    expect(find.text('Julio César Pérez Ramírez'), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-pildora')), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-lupa')), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-perfil')), findsOneWidget);
    // Sin chip de rol como pieza separada (M-6).
    expect(find.byType(Chip), findsNothing);
    // La fila única: la cabecera vieja de dos filas
    // medía ~108 dp; la fina vive en ~56.
    expect(alto, lessThanOrEqualTo(64),
        reason: 'cabecera de una fila: $alto dp');
    // 1.49.1: en «al día» no hay banda (cero espacio
    // muerto permanente — la banda es condicional).
    expect(find.byKey(const ValueKey('banda-sync')), findsNothing);
  });

  testWidgets(
      '1.49.1: con el aviso persistido, la '
      'banda aparece BAJO la fila y la fila no cambia', (t) async {
    // Un solo bombeo y el estado cambia por el MISMO
    // flujo: el StreamBuilder conserva su última foto
    // si se le cambia el stream entre bombeos, así que
    // el cambio de estado se hace como en producción
    // (emisión nueva sobre el mismo canal).
    final ctl = StreamController<SyncStatus>.broadcast();
    addTearDown(ctl.close);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            CabeceraMarco(
              rol: 'Dueño',
              nombre: 'Julio César Pérez Ramírez',
              onSyncTap: () {},
              onLupa: () {},
              onAccionPerfil: (_) {},
              flujoSync: ctl.stream,
              estadoSyncInicial: _alDia(),
            ),
          ],
        ),
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('banda-sync')), findsNothing);
    final altoFila = t.getSize(find.byType(CabeceraMarco)).height;
    ctl.add(SyncStatus(
      enLinea: true,
      hayNovedades: false,
      lastOk: DateTime(2026, 12, 12, 8, 0),
      avisoSyncCorto: 'Falló la sincronización',
      avisoSyncTs: DateTime(2026, 12, 12, 8, 0),
    ));
    await t.pump();
    // Sin settle: la animación de la banda se deja
    // terminar con duraciones explícitas (el
    // AnimatedSize detecta el tamaño nuevo en el primer
    // frame y anima desde el segundo).
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('banda-sync')), findsOneWidget);
    expect(find.text('Falló la sincronización'), findsOneWidget);
    final altoConBanda = t.getSize(find.byType(CabeceraMarco)).height;
    expect(altoConBanda, greaterThan(altoFila),
        reason: 'la banda suma su alto bajo la fila');
    // La identidad y las acciones siguen en su sitio.
    expect(find.byKey(const ValueKey('marco-perfil')), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-lupa')), findsOneWidget);
  });

  testWidgets(
      'plegada: el nombre se recoge; el icono de '
      'sync y los demás iconos quedan', (t) async {
    final altoPlena = await _alto(t, false);
    final altoPlegada = await _alto(t, true);
    expect(find.byKey(const ValueKey('cabecera-nombre-pleno')), findsNothing);
    expect(find.byKey(const ValueKey('marco-pildora')), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-lupa')), findsOneWidget);
    expect(find.byKey(const ValueKey('marco-perfil')), findsOneWidget);
    // Misma fila: el plegado ya no ahorra alto (el ahorro
    // fue estructural, la fila de la píldora), ahorra
    // ancho para los iconos.
    expect((altoPlena - altoPlegada).abs(), lessThan(8));
  });

  testWidgets('al desplegar, el nombre vuelve entero', (t) async {
    await _alto(t, true);
    expect(find.text('Julio César Pérez Ramírez'), findsNothing);
    await _alto(t, false);
    expect(find.text('Julio César Pérez Ramírez'), findsOneWidget);
  });

  test(
      'contrato: la cáscara pliega por scroll con '
      'histéresis y pasa el estado a la cabecera', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home, contains('_cabeceraPlegada'));
    expect(home, contains('NotificationListener<ScrollNotification>'));
    expect(home, contains('plegada: _cabeceraPlegada'));
    final marco = File('lib/ui/marco.dart').readAsStringSync();
    expect(marco, contains('IconoSyncCabecera'));
    expect(marco, isNot(contains('anchoCompleto')));
  });
}
