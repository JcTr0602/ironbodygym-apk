/// F2S-10 (1.48): agrupación de miles al MOSTRAR y la
/// regla del teléfono completo (el dígito de más se
/// descarta; el número escrito se conserva).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  test('F2S-10: agruparImportePad agrupa la parte entera', () {
    expect(agruparImportePad(''), '');
    expect(agruparImportePad('500'), '500');
    expect(agruparImportePad('4000'), '4.000');
    expect(agruparImportePad('12500.50'), '12.500.50');
    expect(agruparImportePad('1000000'), '1.000.000');
  });

  test('F2S-10: teclear sobre un local completo descarta el dígito', () {
    const fmt = FormateadorTelefono();
    const viejo = TextEditingValue(
      text: '58123456',
      selection: TextSelection.collapsed(offset: 8),
    );
    const nuevo = TextEditingValue(
      text: '581234567',
      selection: TextSelection.collapsed(offset: 9),
    );
    final r = fmt.formatEditUpdate(viejo, nuevo);
    expect(r.text, '58123456');
    expect(r.selection.end, 8);
  });

  test('F2S-10: borrar de un local completo sí pasa', () {
    const fmt = FormateadorTelefono();
    const viejo = TextEditingValue(
      text: '58123456',
      selection: TextSelection.collapsed(offset: 8),
    );
    const nuevo = TextEditingValue(
      text: '5812345',
      selection: TextSelection.collapsed(offset: 7),
    );
    final r = fmt.formatEditUpdate(viejo, nuevo);
    expect(r.text, '5812345');
  });
}
