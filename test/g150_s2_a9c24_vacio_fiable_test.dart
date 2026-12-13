// 1.50 A9c-24: vacío definitivo solo con datos fiables.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('el vacío «Sin verificar» precede al definitivo y ofrece reintentar',
      () {
    final s = File('lib/ui/invitados.dart').readAsStringSync();
    final i = s.indexOf("titulo: 'Sin verificar'");
    final j = s.indexOf("titulo: 'Todavía no hay invitados'");
    expect(i, greaterThan(0));
    expect(j, greaterThan(i));
    final cuerpo = s.substring(i - 400, i);
    expect(cuerpo, contains('_hayMasInvitados || _conteos == null'));
    expect(s.substring(i, i + 500), contains("textoAccion: 'Reintentar'"));
  });
}
