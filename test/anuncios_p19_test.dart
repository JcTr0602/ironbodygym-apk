/// ANUNCIOS P-19 — chip de estado honesto ante ventana
/// corrupta (adjudicación AN-05): estadoEn devuelve
/// 'ventana_invalida' cuando desde/hasta no son null y
/// no parsean, en vez de caer a 'visible'.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';

AnuncioAdmin _con({String? desde, String? hasta, bool activo = true}) =>
    AnuncioAdmin(
      id: 1,
      titulo: 'Aviso',
      cuerpoMd: 'Texto',
      audiencia: 'todos',
      clienteIds: const [],
      descartable: true,
      desde: desde,
      hasta: hasta,
      activo: activo,
      creadoEn: '2026-11-01T00:00:00Z',
      actualizadoEn: '2026-11-01T00:00:00Z',
    );

void main() {
  final ahora = DateTime.utc(2026, 11, 28, 12);

  test('P-19 · hasta ilegible ⇒ ventana_invalida (no visible)', () {
    expect(_con(hasta: 'no-es-fecha').estadoEn(ahora), 'ventana_invalida');
  });

  test('P-19 · desde ilegible ⇒ ventana_invalida', () {
    expect(_con(desde: 'ayer').estadoEn(ahora), 'ventana_invalida');
  });

  test('P-19 · ventana válida sigue como hoy', () {
    expect(_con(desde: '2026-12-01T00:00:00Z').estadoEn(ahora),
        'programado');
    expect(_con(hasta: '2026-11-01T00:00:00Z').estadoEn(ahora),
        'expirado');
    expect(_con().estadoEn(ahora), 'visible');
  });

  test('P-19 · retirado sigue mandando sobre la ventana', () {
    expect(_con(hasta: 'no-es-fecha', activo: false).estadoEn(ahora),
        'retirado');
  });
}
