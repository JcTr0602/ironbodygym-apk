/// P-GES-49 (Gestión 1.48): info pública del gym — el
/// diálogo de ajuste de clave muestra el teléfono a
/// contrastar; los cambios se detectan por listener.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  test('clave de teléfono: el contraste enseña el número normalizado '
      'y su forma wa.me', () {
    final t = textoContrasteClaveInfoPublica(
        'whatsapp_dueno', '+53 5083 9380');
    expect(t, contains('50839380'));
    expect(t, contains('wa.me/5350839380'));
    expect(t, contains('Teléfono a contrastar'));
  });

  test('clave de teléfono inválida: se enseña el valor tal cual, '
      'sin inventar un número', () {
    final t =
        textoContrasteClaveInfoPublica('whatsapp_dueno', '123');
    expect(t, '123');
  });

  test('clave que no es de teléfono: el valor se enseña tal cual', () {
    expect(
        textoContrasteClaveInfoPublica(
            'instagram_usuario', 'iron_body_tdad'),
        'iron_body_tdad');
    // La URL del grupo NO es clave de teléfono.
    expect(
        textoContrasteClaveInfoPublica(
            'whatsapp_grupo_url', 'https://chat.whatsapp.com/abc'),
        'https://chat.whatsapp.com/abc');
  });
}
