/// 1.39 (Yunque Y-07) — cazador: los temporizadores de
/// los barridos diferidos de E-2 (25 s / 65 s) se
/// cancelan al perderse la sesión.
///
/// En la base solo se cancelaban al re-armar o por la
/// costura de test: tras cerrar sesión (o vencer) dentro
/// de la ventana, el barrido disparaba igual y verificaba
/// las ops locales con la sesión vigente en ese momento.
///
/// La corrección: SyncEngine expone
/// cancelarBarridosDiferidos() y se engancha a la
/// pérdida de sesión (onAuthStateChange sin sesión),
/// como PermisosEntrenador y AccesoAppCache. Aquí se
/// caza el método y el enganche queda guardado por
/// fuente; el disparo SIN cancelar es el control (la
/// batería de E-2 lo cubre entero).
library;

import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  group('Y-07 · barridos diferidos y fin de sesión', () {
    test('cancelarBarridosDiferidos: lo armado no '
        'dispara jamás', () {
      fakeAsync((async) {
        final engine = SyncEngine.instance;
        var disparos = 0;
        engine.armarBarridosDiferidosParaTest(() async {
          disparos++;
        });
        engine.cancelarBarridosDiferidos();
        async.elapse(const Duration(minutes: 5));
        expect(disparos, 0,
            reason: 'ni el de 25 s ni el de 65 s corren '
                'tras perder la sesión');
      });
    });

    test('control: sin cancelar, los dos barridos '
        'disparan a sus horas (25 s y 65 s)', () {
      fakeAsync((async) {
        final engine = SyncEngine.instance;
        var disparos = 0;
        engine.armarBarridosDiferidosParaTest(() async {
          disparos++;
        });
        async.elapse(const Duration(seconds: 24));
        expect(disparos, 0);
        async.elapse(const Duration(seconds: 1));
        expect(disparos, 1, reason: 'el primero, a 25 s');
        async.elapse(const Duration(seconds: 40));
        expect(disparos, 2, reason: 'el segundo, a 65 s');
        async.elapse(const Duration(minutes: 5));
        expect(disparos, 2,
            reason: 'no hay un tercer disparo escondido');
        engine.cancelarBarridosDiferidosParaTest();
      });
    });

    test('cancelar sin nada armado es un no-op seguro '
        '(y repetirlo también)', () {
      final engine = SyncEngine.instance;
      engine.cancelarBarridosDiferidos();
      engine.cancelarBarridosDiferidos();
    });

    test('el enganche a la pérdida de sesión vive en el '
        'motor (guarda de fuente)', () {
      final s = File('lib/sync.dart').readAsStringSync();
      expect(s.contains('onAuthStateChange'), isTrue,
          reason: 'el motor se engancha al stream de '
              'auth como PermisosEntrenador/AccesoAppCache');
      expect(
          s.contains(
              'if (d.session == null) cancelarBarridosDiferidos();'),
          isTrue,
          reason: 'sin sesión → se cancelan los barridos '
              'de la sesión saliente');
    });
  });
}
