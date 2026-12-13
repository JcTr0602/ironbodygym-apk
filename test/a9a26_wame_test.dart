import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  test('A9a-26: wa.me desnudo se rechaza como chat.whatsapp.com desnudo', () {
    expect(validarValorInfoPublica('whatsapp_grupo_url', 'https://wa.me'),
        isNotNull);
    expect(validarValorInfoPublica('whatsapp_grupo_url', 'https://wa.me/'),
        isNotNull);
    expect(
        validarValorInfoPublica(
            'whatsapp_grupo_url', 'https://chat.whatsapp.com/'),
        isNotNull);
  });
  test('A9a-26: enlaces con segmento siguen válidos', () {
    expect(
        validarValorInfoPublica(
            'whatsapp_grupo_url', 'https://chat.whatsapp.com/AbC123'),
        isNull);
    expect(
        validarValorInfoPublica(
            'whatsapp_grupo_url', 'https://wa.me/5350839380'),
        isNull);
  });
}
