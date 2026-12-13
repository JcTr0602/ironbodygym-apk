import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('A9a-15: PostgrestException no reconocida es SERVIDOR, no transporte',
      () {
    final e = mapearErrorInvitado(
        PostgrestException(message: 'error raro del servidor xyz'));
    expect(e.codigo, 'SERVIDOR');
    expect(esErrorTransporteInvitado(e), isFalse);
  });
  test('A9a-15: error genérico sigue RED/transporte', () {
    final e = mapearErrorInvitado(Exception('socket cerrado'));
    expect(e.codigo, 'RED');
    expect(esErrorTransporteInvitado(e), isTrue);
  });
}
