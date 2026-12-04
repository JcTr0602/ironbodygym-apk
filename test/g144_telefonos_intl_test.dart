// test/g144_telefonos_intl_test.dart (Gestion)
// GESTIÓN 1.44 · números internacionales, FASE 1
// (registro + WhatsApp + avisos): un número extranjero
// guardado completo (código de país + número, sin «+»)
// se puede teclear/pegar, valida, se guarda entero, se
// pinta entero y produce su enlace wa.me — hasta la
// 1.43 el validador solo aceptaba el móvil cubano de 8
// dígitos y el formateador truncaba lo pegado a 8,
// guardando el número de otra persona. La convención
// la estrenó la ficha de Yami Martinez (247):
// 17869255074 en `movil`.
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  group('validarTelefono', () {
    test('el cubano de siempre sigue válido', () {
      expect(validarTelefono('58191577'), isTrue);
      expect(validarTelefono('61234567'), isTrue);
    });

    test('el internacional completo valida', () {
      expect(validarTelefono('17869255074'), isTrue);
      expect(validarTelefono('+1 (786) 925-5074'), isTrue);
      expect(validarTelefono('34612345678'), isTrue);
    });

    test('lo que no es ni cubano ni internacional, no', () {
      expect(validarTelefono('12345'), isFalse);
      expect(validarTelefono('5123456'), isFalse);
      expect(validarTelefono('05312345678'), isFalse,
          reason: 'con cero inicial no es E.164');
      expect(validarTelefono('5358191577'), isFalse,
          reason: 'la forma con prefijo 53 no es una '
              'forma guardada: sanitizar la colapsa antes');
      expect(validarTelefono('21234567'), isFalse,
          reason: '8 dígitos que no empiezan en 5/6 no '
              'son un móvil cubano');
    });
  });

  group('sanitizarTelefono', () {
    test('el cubano se guarda en 8 limpios, con o sin 53', () {
      expect(sanitizarTelefono('58191577'), '58191577');
      expect(sanitizarTelefono('+53 5819 1577'), '58191577');
      expect(sanitizarTelefono('5358191577'), '58191577');
    });

    test('el internacional se guarda COMPLETO', () {
      expect(sanitizarTelefono('+1 (786) 925-5074'),
          '17869255074');
      expect(sanitizarTelefono('17869255074'), '17869255074');
      expect(sanitizarTelefono('+34 612 34 56 78'),
          '34612345678');
    });

    test('la basura sigue devolviendo null', () {
      expect(sanitizarTelefono('123'), isNull);
      expect(sanitizarTelefono(''), isNull);
    });
  });

  group('wa.me y pintado', () {
    test('el internacional ya es su forma wa.me', () {
      expect(normalizarTelefonoWaMe('17869255074'),
          '17869255074');
      expect(normalizarTelefonoWaMe('58191577'), '5358191577');
      expect(normalizarTelefonoWaMe(''), '');
    });

    test('el efectivo de una ficha con móvil extranjero', () {
      final c = <String, dynamic>{'movil': '17869255074'};
      expect(telefonoEfectivoWa(c), '17869255074');
      expect(telefonoEfectivoLocal(c), '+17869255074');
      // Y la ficha NO cae en «Sin móvil» (H de la 1.43:
      // el filtro juzga por el teléfono efectivo).
      expect(clienteSinMovilBuscar(c), isFalse);
    });

    test('el cubano se pinta local como siempre', () {
      final c = <String, dynamic>{'telefono': '58191577'};
      expect(telefonoEfectivoLocal(c), '58191577');
      expect(clienteSinMovilBuscar(<String, dynamic>{}), isTrue);
    });
  });

  group('limpiarDigitosTelefono (tecleo/pegado)', () {
    test('el cubano no cambia: colapsa el 53 y acota a 8', () {
      expect(limpiarDigitosTelefono('5358191577'), '58191577');
      expect(limpiarDigitosTelefono('581915779'), '58191577');
      expect(limpiarDigitosTelefono('512345678901'), '51234567',
          reason: 'sin «+», una cadena larga sigue siendo '
              'un local mal tecleado (regla 1.36 intacta)');
    });

    test('el internacional PEGADO con «+» se conserva', () {
      expect(limpiarDigitosTelefono('+1 (786) 925-5074'),
          '17869255074');
      expect(limpiarDigitosTelefono('+34 612 34 56 78'),
          '34612345678');
    });
  });
}
