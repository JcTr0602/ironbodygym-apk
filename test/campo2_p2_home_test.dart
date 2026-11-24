/// 1.34 Campo 2 (P-2b): al terminar una sync, Home solo
/// reconstruye el pilar VISIBLE; los demás reutilizan su
/// cuerpo memoizado y se reconstruyen al activarse.
///
/// El mecanismo es la identidad de widget: el build de
/// Home pasa por _pilarParaMostrar, que devuelve la
/// MISMA instancia guardada para un pilar inactivo
/// (Flutter no reconstruye un subárbol cuyo widget es
/// idéntico) y construye fresco el activo. Estos
/// contratos fijan el cableado; el comportamiento de la
/// cáscara lo cubren el banco de widgets y las suites de
/// Home (navegación entre pilares incluida).
///
/// 1.39 (Hydrogen H-13, adjudicado; re-fijado): la marca
/// de suciedad _pilaresSucios se retiró — era estado
/// write-only que ninguna decisión leía. La memoización
/// de P-2 queda intacta; los dos contratos de suciedad
/// pasan a fijar su ausencia.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/home.dart').readAsStringSync();

  group('P-2b · pilares de Home', () {
    test('el IndexedStack pinta vía _pilarParaMostrar', () {
      expect(src, contains('child: _pilarParaMostrar(i, esDueno),'));
    });

    test('_pilarParaMostrar reutiliza la instancia del '
        'inactivo y construye fresco el activo', () {
      final ini = src.indexOf('Widget _pilarParaMostrar');
      final fin = src.indexOf('Widget _cuerpoPilar', ini);
      final cuerpo = src.substring(ini, fin);
      expect(cuerpo, contains('if (i == _pilarActivo)'));
      expect(cuerpo, contains('_cuerpoPilarCache[i]'));
      expect(cuerpo, contains('return cache;'));
    });

    test('la marca de suciedad write-only se retiró '
        '(H-13): ningún sitio la escribe ni la limpia',
        () {
      expect(src, isNot(contains('_pilaresSucios.addAll')));
      expect(src, isNot(contains('_pilaresSucios.remove')));
      expect(src, isNot(contains('final Set<int> _pilaresSucios')));
    });
  });
}
