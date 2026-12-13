// 1.50 A7c-16: bolsa «Sin turno» de Mi Día.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_dia.dart';

void main() {
  test('turnos conocidos normalizan como antes', () {
    expect(claveTurnoDiarioMiDia('mañana'), 'mañana');
    expect(claveTurnoDiarioMiDia(' MANANA '), 'mañana');
    expect(claveTurnoDiarioMiDia('Tarde'), 'tarde');
    expect(claveTurnoDiarioMiDia('noche'), 'noche');
  });
  test('ausente o desconocido va a la bolsa, no a «mañana»', () {
    expect(claveTurnoDiarioMiDia(null), kClaveSinTurnoMiDia);
    expect(claveTurnoDiarioMiDia(''), kClaveSinTurnoMiDia);
    expect(claveTurnoDiarioMiDia('madrugada'), kClaveSinTurnoMiDia);
    expect(claveTurnoDiarioMiDia('manana2'), kClaveSinTurnoMiDia);
  });
}
