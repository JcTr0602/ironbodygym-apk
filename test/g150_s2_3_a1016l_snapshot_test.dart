// 1.50 S2-3 (A10-16·l): el guardado del anuncio trabaja
// con un snapshot inmutable tomado al pulsar guardar.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';

void main() {
  test('conImagenPath conserva todo y cambia solo la foto', () {
    const d = DatosAnuncio(
      id: 3,
      titulo: 'T',
      cuerpoMd: 'C',
      audiencia: 'especificos',
      clienteIds: [1, 2],
      descartable: true,
      desdeHabana: null,
      hastaHabana: null,
      activo: true,
      imagenPath: null,
    );
    final s = d.conImagenPath('img/x.jpg');
    expect(s.imagenPath, 'img/x.jpg');
    expect(s.titulo, 'T');
    expect(s.clienteIds, [1, 2]);
    expect(identical(s.clienteIds, d.clienteIds), isFalse);
  });

  test('A10-16·l · _enviar usa el snapshot', () {
    final src = File('lib/ui/panel_anuncios.dart').readAsStringSync();
    expect(src.contains('var snapshot = _datosDelFormulario();'), isTrue);
    expect(src.contains('await widget.guardar(snapshot);'), isTrue);
    expect(src.contains('if (_guardando) return;'), isTrue);
  });
}
