// 1.50 (A1-20·c): el freno de emisión de la huella se
// mide desde el último INTENTO (aunque fallara), solo
// para pasadas automáticas sin datos movidos ni cambio
// de resultado. Manual/instalación/bajada completa y
// los movimientos de datos quedan intactos.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/huella_sync.dart';

void main() {
  const ahora = 100000;

  bool freno({
    String tipo = 'ciclo',
    String origen = 'automatica',
    int subidos = 0,
    int bajados = 0,
    String resultado = 'ok',
    String? ultConf = 'ok',
    int? ultConfEpoch = 0,
    String? ultIntentoRes = 'ok',
    int? ultIntentoEpoch,
  }) =>
      frenoEmisionHuella(
        tipo: tipo,
        origen: origen,
        subidos: subidos,
        bajados: bajados,
        resultado: resultado,
        ultimoResultadoConfirmado: ultConf,
        ultimoConfirmadoEpoch: ultConfEpoch,
        ahoraEpoch: ahora,
        ultimoIntentoResultado: ultIntentoRes,
        ultimoIntentoEpoch: ultIntentoEpoch,
      );

  test('intento fallido hace 10 min frena la pasada automática', () {
    // Confirmado hace 1 h (el latido viejo emitiría), pero
    // se INTENTÓ hace 10 min sin datos ni cambio: frena.
    expect(freno(ultConfEpoch: ahora - 3600, ultIntentoEpoch: ahora - 600),
        isFalse);
  });

  test('a los 30 min del intento vuelve a emitir', () {
    expect(freno(ultConfEpoch: ahora - 3600, ultIntentoEpoch: ahora - 1800),
        isTrue);
  });

  test('sin intento registrado manda lo confirmado (legado)', () {
    expect(freno(ultConfEpoch: ahora - 3600, ultIntentoEpoch: null), isTrue);
    expect(freno(ultConfEpoch: ahora - 600, ultIntentoEpoch: null), isFalse);
  });

  test('manual, datos movidos o cambio de resultado nunca frenan', () {
    expect(
        freno(
            origen: 'manual',
            ultConfEpoch: ahora - 3600,
            ultIntentoEpoch: ahora - 60),
        isTrue);
    expect(
        freno(
            subidos: 1,
            ultConfEpoch: ahora - 3600,
            ultIntentoEpoch: ahora - 60),
        isTrue);
    expect(
        freno(
            resultado: 'error',
            ultConfEpoch: ahora - 3600,
            ultIntentoEpoch: ahora - 60),
        isTrue);
  });
}
