// 1.50 A9b-22: nombres ambiguos fuera de las cifras personales.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/entrenador_identidad.dart';

void main() {
  final ambiguos =
      nombresAmbiguosEntrenadores({1: 'Duany', 2: 'Gabriel', 3: 'duany '});
  test('el canon detecta el nombre compartido', () {
    expect(ambiguos, {'duany'});
  });
  test('fila sin ID con nombre ambiguo no es de nadie', () {
    final c = clasificarFilaEntrenador(
      {'registrado_por_nombre': 'Duany'},
      telegramId: 1,
      nombre: 'Duany',
      nombresAmbiguos: ambiguos,
    );
    expect(c, AtribucionFilaEntrenador.ambigua);
  });
  test('con ID manda el ID aunque el nombre sea ambiguo', () {
    expect(
        clasificarFilaEntrenador(
          {'registrado_por_nombre': 'Duany', 'telegram_user_id': 1},
          telegramId: 1,
          nombre: 'Duany',
          nombresAmbiguos: ambiguos,
        ),
        AtribucionFilaEntrenador.propia);
    expect(
        clasificarFilaEntrenador(
          {'registrado_por_nombre': 'Duany', 'telegram_user_id': 3},
          telegramId: 1,
          nombre: 'Duany',
          nombresAmbiguos: ambiguos,
        ),
        AtribucionFilaEntrenador.ajena);
  });
  test('nombre único sin ID sigue atribuyendo como antes', () {
    expect(
        clasificarFilaEntrenador(
          {'registrado_por_nombre': 'Gabriel'},
          telegramId: 2,
          nombre: 'Gabriel',
          nombresAmbiguos: ambiguos,
        ),
        AtribucionFilaEntrenador.propia);
  });
}
