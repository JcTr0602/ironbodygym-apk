// 20×20 T4 · Grupo 3 (acceso-en-la-ficha) — pines de
// fuente sobre lib/ui/ficha_acceso.dart, el estilo de la
// casa para esta superficie (ver g150_bb2_b2b16).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha_acceso.dart').readAsStringSync();

  test('S03-121 · las acciones van antes de la foto personal',
      () {
    final iDatos = s.indexOf('_seccionDatos(),');
    final iAcciones = s.indexOf('_seccionAcciones(),', iDatos);
    final iFoto = s.indexOf('SeccionFotoPersonal(', iDatos);
    expect(iAcciones, greaterThan(iDatos));
    expect(iAcciones, lessThan(iFoto));
  });

  test('S03-134 · con revocado, el principal es «Reactivar '
      'acceso» y no vive en las ocasionales', () {
    // El principal condicional por estado existe.
    expect(s, contains('final principal = revocado'));
    // Reactivar se construye UNA vez (en el principal):
    // botón + título de su confirmación.
    final iPrincipal = s.indexOf('final principal = revocado');
    final iOcasionales = s.indexOf('final ocasionales');
    final iReactivar = s.indexOf("label: const Text('Reactivar acceso')");
    expect(iReactivar, greaterThan(iPrincipal));
    expect(iReactivar, lessThan(iOcasionales));
    // Y «Restablecer acceso» ya no se pinta deshabilitado
    // por revocado: su guarda es solo _ocupado.
    expect(s, isNot(contains('_ocupado || revocado')));
  });

  test('S03-136 · con bloqueado, «Restablecer acceso» baja '
      'a OutlinedButton (un solo primario)', () {
    final iPrincipal = s.indexOf('final principal = revocado');
    final tramo = s.substring(iPrincipal, s.indexOf('botonBloqueo', iPrincipal));
    expect(tramo, contains(': bloqueado'));
    expect(tramo, contains('OutlinedButton.icon('));
    expect(tramo, contains('FilledButton.icon('));
  });

  test('S03-135 · el botón de teléfono ya no desaparece con '
      'el acceso revocado', () {
    final iTel = s.indexOf('final Widget? botonTelefono');
    final tramo = s.substring(iTel, s.indexOf('return Tarjeta(', iTel));
    expect(tramo, isNot(contains('revocado\n        ? null')));
    expect(tramo, isNot(contains('revocado ? null')));
    expect(tramo, contains('cambiarTelefonoAcceso('));
  });
}
