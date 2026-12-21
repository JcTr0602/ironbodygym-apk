// 20×20 T4 · Grupo 2 (credenciales-entrenadores) —
// S08-123 se prueba sobre la función pura del texto de
// credenciales; S08-116/128/129 se fijan con pines de
// fuente (el estilo de la casa para estas invariantes).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/usuarios.dart';

void main() {
  group('S08-123 · la vista previa no se come la contraseña', () {
    test('una contraseña con asteriscos se enseña ÍNTEGRA '
        'en pantalla', () {
      const pass = 'cla*ve*2026';
      final pantalla =
          textoCredencialesStaff('duany', pass, paraPantalla: true);
      expect(pantalla, contains(pass));
      // Sin asteriscos de formato en las etiquetas.
      expect(pantalla, contains('Contraseña: $pass'));
      expect(pantalla, contains('Usuario: duany'));
      expect(pantalla, isNot(contains('*Usuario:*')));
    });

    test('el texto para copiar conserva el formato de '
        'WhatsApp y la contraseña íntegra', () {
      const pass = 'cla*ve*2026';
      final copia = textoCredencialesStaff('duany', pass);
      expect(copia, contains('*Contraseña:* $pass'));
      expect(copia, contains('*Iron Body Gym*'));
    });

    test('sin asteriscos en la clave, pantalla y copia '
        'solo difieren en el formato', () {
      final pantalla =
          textoCredencialesStaff('duany', 'clave2026', paraPantalla: true);
      expect(pantalla, isNot(contains('*')));
    });
  });

  group('pines de fuente · usuarios.dart', () {
    final src = File('lib/ui/usuarios.dart').readAsStringSync();

    test('S08-116 · compartir pasa por la confirmación del '
        'servidor', () {
      expect(src, contains('_compartirTrasConfirmar'));
      expect(src, contains("estado == 'aplicada'"));
      expect(src, contains('LocalDb.instance.estadoOp(opUuid)'));
      // encolarAdminUsuario devuelve el uuid de su op.
      expect(src, contains('Future<String> encolarAdminUsuario'));
      // Ningún llamador comparte a ciegas: los dos flujos
      // (acción y crear) pasan por el ayudante.
      final directos = RegExp(r'_compartirCredenciales\(')
          .allMatches(src)
          .length;
      // Definición + llamada SOLO desde _compartirTrasConfirmar.
      expect(directos, 2);
    });

    test('S08-129 · ambos diálogos de contraseña piden '
        'confirmación', () {
      expect('Confirmar contraseña'.allMatches(src).length,
          greaterThanOrEqualTo(2));
      expect(
          src,
          contains(
              "'La confirmación no coincide con la contraseña.'"));
    });

    test('S08-128 · el diálogo de crear devuelve lo validado',
        () {
      expect(src,
          contains('(nombre: _nombreCtrl.text.trim(), pass: passNormalizada)'));
    });

    test('S08-123 · la vista previa usa la variante de '
        'pantalla, no replaceAll', () {
      expect(src, contains('paraPantalla: true'));
      expect(src, isNot(contains("texto.replaceAll('*', '')")));
    });
  });
}
