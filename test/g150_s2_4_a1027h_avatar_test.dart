// 1.50 S2-4 (A10-27·h): el avatar de usuarios se invalida
// cuando el pull indica cambio de foto; sin red se conserva.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-27·h · sello de pull y fecha de caché en el avatar', () {
    final fotos = File('lib/fotos.dart').readAsStringSync();
    expect(fotos.contains('fechaCambioEnCache'), isTrue);
    final src = File('lib/ui/usuarios.dart').readAsStringSync();
    expect(src.contains('selloPull'), isTrue);
    expect(src.contains('old.selloPull != widget.selloPull'), isTrue);
    expect(src.contains('FileImage(f).evict()'), isTrue);
  });
}
