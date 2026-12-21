// 20×20 T4 · Grupo 4 (guarda-de-protegido) — M12 P-01 se
// prueba sobre la función pura; S01-149, S02-32, S03-01 y
// S09 m120a-01 se fijan con pines de fuente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cliente_protegido.dart';

void main() {
  group('M12 P-01 · la normalización falla CERRADO', () {
    test('la cadena vacía es protegido (valor presente no '
        'reconocido)', () {
      expect(clienteEstaProtegido({'protegido': ''}), isTrue);
    });

    test('las formas conocidas de «no» siguen visibles', () {
      expect(clienteEstaProtegido({'protegido': '0'}), isFalse);
      expect(clienteEstaProtegido({'protegido': 'false'}), isFalse);
      expect(clienteEstaProtegido({'protegido': 0}), isFalse);
      expect(clienteEstaProtegido({'protegido': false}), isFalse);
      expect(clienteEstaProtegido({'protegido': null}), isFalse);
      expect(clienteEstaProtegido({}), isFalse);
    });

    test('las formas de «sí» y las desconocidas protegen', () {
      expect(clienteEstaProtegido({'protegido': '1'}), isTrue);
      expect(clienteEstaProtegido({'protegido': 'true'}), isTrue);
      expect(clienteEstaProtegido({'protegido': 1}), isTrue);
      expect(clienteEstaProtegido({'protegido': 'quien-sabe'}), isTrue);
      // Con espacios no es la forma conocida: falla cerrado.
      expect(clienteEstaProtegido({'protegido': ' 0'}), isTrue);
    });
  });

  group('pines de fuente · la guarda en cada superficie', () {
    test('S02-32 · el extracto de nota lleva la guarda en '
        'buscar.dart', () {
      final s = File('lib/ui/buscar.dart').readAsStringSync();
      expect(s, contains('extractoNota: _enNotas && !protegidoFila'));
    });

    test('S01-149 · la fila de comprador se suprime con '
        'esProtegido en actividad.dart', () {
      final s = File('lib/ui/actividad.dart').readAsStringSync();
      expect(s, contains('{bool esProtegido = false})'));
      expect(s, contains('esProtegido: esProtegido'));
      final i = s.indexOf('final comprador = esProtegido');
      expect(i, greaterThan(0));
    });

    test('S03-01 · la puerta manda también sobre '
        'fotoEnPantalla en ficha.dart', () {
      final s = File('lib/ui/ficha.dart').readAsStringSync();
      expect(s, contains('if (foto != null || fila != null)'));
      expect(s, contains('if (!mostrarFotoFicha('));
    });

    test('S09 m120a-01 · la miniatura de reserva no pinta '
        'el dato en espera', () {
      final s = File('lib/ui/reservas.dart').readAsStringSync();
      expect(
          s,
          contains(
              'snap.connectionState == ConnectionState.done ? snap.data : null'));
    });
  });
}
