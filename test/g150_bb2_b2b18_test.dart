// 1.50 B2b-18: selector de suplemento con alto acotado,
// precio como trailing en negrita y «Sin precio».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();
  final i = s.indexOf('class _DialogoElegirSuplementoState');
  final tramo = s.substring(i);

  test('alto acotado con lista shrinkWrap, no 380 fijo', () {
    expect(tramo, contains('BoxConstraints(maxHeight: 380)'));
    expect(tramo, contains('shrinkWrap: true,'));
    expect(tramo, isNot(contains('height: 380,')));
  });

  test('precio nulo = «Sin precio», nunca 0 forzado', () {
    expect(tramo, contains("'Sin precio'"));
    expect(tramo, isNot(contains("?.toDouble() ??\n                                0")));
    expect(tramo, contains('trailing: Text('));
  });
}
