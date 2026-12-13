// 1.50 A5b-25: concepto real por periodo y validación de envío.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/transferencia.dart';

void main() {
  test('concepto según el periodo real', () {
    expect(conceptoMensajeTransferencia('semanal'), 'semana');
    expect(conceptoMensajeTransferencia('quincenal'), 'quincena');
    expect(conceptoMensajeTransferencia('personalizado'),
        'período personalizado');
    expect(conceptoMensajeTransferencia('mensual'), 'mensualidad');
  });
  test('el mensaje lleva el concepto pasado, no siempre mensualidad', () {
    final m = mensajeDatosTransferencia(
      bandec: '1234567890123456',
      bpa: '',
      movil: '51234567',
      titular: 'Jc',
      montoTxt: '1 000',
      concepto: conceptoMensajeTransferencia('semanal'),
    );
    expect(m, contains('paga tu semana'));
    expect(m, isNot(contains('paga tu mensualidad')));
  });
  test('motivos: tarjeta de 15 dígitos y móvil imposible bloquean', () {
    final motivos = motivosDatosTransferenciaInvalidos(
        bandec: '123456789012345', bpa: '', movil: '123');
    expect(motivos.length, 2);
    expect(
        motivosDatosTransferenciaInvalidos(
            bandec: '1234567890123456', bpa: '', movil: '51234567'),
        isEmpty);
  });
}
