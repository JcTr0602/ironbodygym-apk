// ARGÓN M2-02 — la guarda de la foto recuperada era
// código muerto: elegirFotoEditada y elegirFotoSegura
// registraban el contexto NUEVO antes de retrieveLostData,
// así que fotoRecuperadaEsDeEsteFlujo leía lo recién
// escrito y devolvía true siempre: la foto de una petición
// interrumpida del cliente A se colaba en el flujo del
// cliente B.
//
// Cazador: con el contexto guardado del cliente 501, una
// petición del cliente 502 que recupera una foto debe
// DESCARTARLA y abrir su selector; con el mismo cliente,
// la recuperada se acepta sin selector. Y al abrir el
// selector, el contexto persistido ya es el de la petición
// nueva (el registro va justo antes, no al entrar).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ironbody_gym/ui/foto_elegir.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> esperaCond(
      WidgetTester tester, bool Function() cond) async {
    for (var i = 0; i < 120; i++) {
      if (cond()) return;
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> drenarBitacora(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(seconds: 6));
    }
  }

  testWidgets('segura · la recuperada de OTRO cliente se '
      'descarta y se abre el selector con el contexto nuevo '
      'ya registrado', (tester) async {
    await registrarContextoFoto(
        flujo: 'ficha_cliente', entidadId: '501');
    var llamadasSelector = 0;
    ContextoFotoPendiente? ctxAlAbrirSelector;
    await tester.pumpWidget(_Arnes(
      onElegir: (context) => elegirFotoSegura(
        context,
        origen: ImageSource.gallery,
        flujoFoto: 'ficha_cliente',
        entidadIdFoto: '502',
        recuperador: () async =>
            LostDataResponse(file: XFile('/tmp/recuperada-de-501.jpg')),
        selector: (origen) async {
          llamadasSelector++;
          ctxAlAbrirSelector = await leerContextoFoto();
          return XFile('/tmp/nueva-de-502.jpg');
        },
      ),
      esXFile: true,
    ));
    await tester.tap(find.text('Elegir'));
    await esperaCond(
        tester, () => find.text('con-foto').evaluate().isNotEmpty);
    expect(
        tester.widget<Text>(find.byKey(const Key('ruta'))).data,
        '/tmp/nueva-de-502.jpg',
        reason: 'la foto del 501 NO puede caer en el flujo '
            'del 502: manda la del selector');
    expect(llamadasSelector, 1,
        reason: 'descartada la ajena, se pide una nueva');
    expect(ctxAlAbrirSelector?.flujo, 'ficha_cliente');
    expect(ctxAlAbrirSelector?.entidadId, '502',
        reason: 'el contexto nuevo se registra justo antes '
            'de abrir el selector');
    await drenarBitacora(tester);
  });

  testWidgets('segura · la recuperada del MISMO cliente se '
      'acepta sin abrir el selector', (tester) async {
    await registrarContextoFoto(
        flujo: 'ficha_cliente', entidadId: '501');
    var llamadasSelector = 0;
    await tester.pumpWidget(_Arnes(
      onElegir: (context) => elegirFotoSegura(
        context,
        origen: ImageSource.gallery,
        flujoFoto: 'ficha_cliente',
        entidadIdFoto: '501',
        recuperador: () async =>
            LostDataResponse(file: XFile('/tmp/recuperada-de-501.jpg')),
        selector: (origen) async {
          llamadasSelector++;
          return XFile('/tmp/otra.jpg');
        },
      ),
      esXFile: true,
    ));
    await tester.tap(find.text('Elegir'));
    await esperaCond(
        tester, () => find.text('con-foto').evaluate().isNotEmpty);
    expect(
        tester.widget<Text>(find.byKey(const Key('ruta'))).data,
        '/tmp/recuperada-de-501.jpg');
    expect(llamadasSelector, 0,
        reason: 'su propia recuperada no pide otra foto');
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
  });

  testWidgets('editada · la recuperada de OTRO cliente no '
      'se acepta: el flujo sigue a su selector',
      (tester) async {
    await registrarContextoFoto(
        flujo: 'ficha_cliente', entidadId: '501');
    var llamadasSelector = 0;
    await tester.pumpWidget(_Arnes(
      onElegir: (context) => elegirFotoEditada(
        context,
        ImageSource.gallery,
        flujoFoto: 'ficha_cliente',
        entidadIdFoto: '502',
        recuperador: () async =>
            LostDataResponse(file: XFile('/tmp/recuperada-de-501.jpg')),
        selector: (origen) async {
          llamadasSelector++;
          return null; // cancela: el flujo cierra sin foto
        },
      ),
      esXFile: false,
    ));
    await tester.tap(find.text('Elegir'));
    await esperaCond(
        tester, () => find.text('sin-foto').evaluate().isNotEmpty);
    expect(llamadasSelector, 1,
        reason: 'si la guarda aceptara la ajena (código '
            'muerto), el selector jamás se abriría');
    await drenarBitacora(tester);
  });
}

class _Arnes extends StatelessWidget {
  final Future<dynamic> Function(BuildContext) onElegir;
  final bool esXFile;
  const _Arnes({required this.onElegir, required this.esXFile});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(home: _Cuerpo(onElegir: onElegir, esXFile: esXFile));
  }
}

class _Cuerpo extends StatefulWidget {
  final Future<dynamic> Function(BuildContext) onElegir;
  final bool esXFile;
  const _Cuerpo({required this.onElegir, required this.esXFile});

  @override
  State<_Cuerpo> createState() => _CuerpoState();
}

class _CuerpoState extends State<_Cuerpo> {
  String? _ruta;
  bool _termino = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          if (_termino)
            Text(_ruta == null ? 'sin-foto' : 'con-foto'),
          if (_ruta != null) Text(_ruta!, key: const Key('ruta')),
          ElevatedButton(
            onPressed: () async {
              final f = await widget.onElegir(context);
              if (!mounted) return;
              setState(() {
                _termino = true;
                _ruta = f == null
                    ? null
                    : (f is XFile ? f.path : (f as File).path);
              });
            },
            child: const Text('Elegir'),
          ),
        ],
      ),
    );
  }
}
