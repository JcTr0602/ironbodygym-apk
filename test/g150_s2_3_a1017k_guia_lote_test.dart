// 1.50 S2-3 (A10-17·k): durante _publicarLote, el
// editor y la sync de la Guía quedan bloqueados con
// aviso breve; se reactivan al terminar el lote.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-17·k · editor y sync bloqueados en el lote', () {
    final src = File('lib/ui/guia_lista.dart').readAsStringSync();
    final i = src.indexOf('Future<void> _abrirEditor(');
    expect(src.substring(i, i + 700).contains('if (_publicandoLote)'),
        isTrue);
    expect(src.contains('if (_sincronizando || _publicandoLote) return;'),
        isTrue);
    expect(src.contains('Espera a que termine la publicación en lote'),
        isTrue);
  });
}
