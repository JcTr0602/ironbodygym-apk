// 1.50 S2-3 (A10-20·g): la verificación del espejo usa
// SyncEngine.tablasEspejo como única lista y declara en
// pantalla que solo compara cantidades antes/después.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  test('A10-20·g · lista única y alcance declarado', () {
    final src = File('lib/ui/admin_secciones.dart').readAsStringSync();
    expect(
        src.contains(
            'static List<String> get _tablas => SyncEngine.tablasEspejo;'),
        isTrue);
    expect(src.contains('solo compara '), isTrue);
    expect(SyncEngine.tablasEspejo.length, greaterThan(10));
  });
}
