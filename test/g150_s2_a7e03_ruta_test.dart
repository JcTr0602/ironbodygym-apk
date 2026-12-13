// 1.50 A7e-03 (CONSERVAR): maintainState global de RutaIron.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:flutter/material.dart';
void main() {
  test('RutaIron nace con maintainState=true', () {
    final r = RutaIron(builder: (_) => const SizedBox());
    expect(r.maintainState, isTrue);
    final s = File('lib/ui/diseno.dart').readAsStringSync();
    expect(s, contains('A7e-03 (CONSERVAR)'));
  });
}
