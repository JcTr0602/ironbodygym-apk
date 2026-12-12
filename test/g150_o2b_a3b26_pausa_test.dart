/// 1.50 (A3b-26): `esCobrableCli` y `motivoNoAvisableCli`
/// comparaban la pausa con `== true` estricto: un pausado
/// con la marca en forma 1/'1'/'true' salía cobrable y
/// avisable. Ahora leen con LocalDb.flagTol.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/clientes_cli.dart';

void main() {
  Map<String, dynamic> cli(Map<String, dynamic> extra) => {
        'id': 5,
        'telefono': '55551122',
        ...extra,
      };

  test('pausa en formas toleradas: no cobrable, motivo enPausa',
      () {
    for (final marca in [1, '1', 'true', true]) {
      final c = cli({'en_pausa': marca});
      expect(esCobrableCli(c, idsCasa: const {}), isFalse,
          reason: 'marca $marca');
      expect(motivoNoAvisableCli(c, idsCasa: const {}),
          MotivoNoAvisable.enPausa,
          reason: 'marca $marca');
      final c2 = cli({'pausado': marca});
      expect(esCobrableCli(c2, idsCasa: const {}), isFalse,
          reason: 'pausado $marca');
    }
  });

  test('sin pausa o pausa en 0: cobrable como siempre', () {
    expect(esCobrableCli(cli({}), idsCasa: const {}), isTrue);
    expect(esCobrableCli(cli({'en_pausa': 0}), idsCasa: const {}),
        isTrue);
    expect(esCobrableCli(cli({'en_pausa': '0'}), idsCasa: const {}),
        isTrue);
  });
}
