/// OLEADA 6 · A10-12·h — la regla de los 8 dígitos del PIN
/// es una sola (telefono8PinAcceso) para el modal
/// individual y el lote masivo: con móvil válido manda el
/// normalizado; con uno no normalizable, los dígitos del
/// crudo — nunca el crudo con espacios/prefijo.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart' show normalizarTelefonoWaMe;
import 'package:ironbody_gym/ui/modal_pin_acceso.dart';

void main() {
  test('A10-12·h · móvil válido: últimos 8 del normalizado', () {
    final telWa = normalizarTelefonoWaMe('+53 5123 4567');
    expect(telWa, '5351234567');
    expect(telefono8PinAcceso('+53 5123 4567', telWa), '51234567');
  });

  test('A10-12·h · no normalizable: dígitos limpios, no el crudo', () {
    final telWa = normalizarTelefonoWaMe('5123');
    expect(telWa, isEmpty);
    expect(telefono8PinAcceso('5123', telWa), '5123');
    expect(telefono8PinAcceso('+1 (555) 010-2233', ''), '15550102233');
  });
}
