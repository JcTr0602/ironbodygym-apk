// 1.50 A6d-07 (CONSERVAR): layout del plan del cliente.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('vista_plan conserva SingleChildScrollView + MarkdownBody shrinkWrap', () {
    final s = File('lib/ui/vista_plan_cliente.dart').readAsStringSync();
    expect(s, contains('SingleChildScrollView'));
    expect(s, contains('MarkdownBody'));
    expect(s, contains('shrinkWrap: true'));
    expect(s, contains('A6d-07 (CONSERVAR)'));
  });
}
